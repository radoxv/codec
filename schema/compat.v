module schema

import base.errors
import base.validate

// CompatibilityIssue describes a single directional compatibility violation.
pub struct CompatibilityIssue {
pub:
	field_id u32
	code     int
	message  string
}

// CompatibilityReport aggregates compatibility issues.
// Single owner; call destroy() idempotently under -gc none.
pub struct CompatibilityReport {
	initialized bool
mut:
	issues []CompatibilityIssue
}

// is_compatible reports true iff the report is initialized and contains 0 issues.
pub fn (r CompatibilityReport) is_compatible() bool {
	return r.initialized && r.issues.len == 0
}

// issue_count returns the number of recorded compatibility issues.
pub fn (r CompatibilityReport) issue_count() int {
	return r.issues.len
}

// issue_at returns the CompatibilityIssue at index.
pub fn (r CompatibilityReport) issue_at(index int) !CompatibilityIssue {
	if !r.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized compatibility report')
	}
	if index < 0 || index >= r.issues.len {
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'issue index out of bounds')
	}
	return r.issues[index]
}

// destroy releases backing storage idempotently under -gc none.
pub fn (mut r CompatibilityReport) destroy() {
	if r.issues.cap > 0 {
		unsafe { r.issues.free() }
	}
	r = CompatibilityReport{}
}

// SchemaDiff records added, removed, and changed field IDs between two schemas.
// Single owner; call destroy() idempotently under -gc none.
pub struct SchemaDiff {
	initialized bool
mut:
	added   []u32
	removed []u32
	changed []u32
}

// added_ids returns a borrowed view of field IDs present in new but absent in old.
pub fn (d &SchemaDiff) added_ids() []u32 {
	return d.added
}

// removed_ids returns a borrowed view of field IDs present in old but absent in new.
pub fn (d &SchemaDiff) removed_ids() []u32 {
	return d.removed
}

// changed_ids returns a borrowed view of field IDs present in both schemas with differing definitions.
pub fn (d &SchemaDiff) changed_ids() []u32 {
	return d.changed
}

// is_empty reports true iff no fields were added, removed, or changed.
pub fn (d &SchemaDiff) is_empty() bool {
	return d.added.len == 0 && d.removed.len == 0 && d.changed.len == 0
}

// destroy releases backing storage idempotently under -gc none.
pub fn (mut d SchemaDiff) destroy() {
	if d.added.cap > 0 {
		unsafe { d.added.free() }
	}
	if d.removed.cap > 0 {
		unsafe { d.removed.free() }
	}
	if d.changed.cap > 0 {
		unsafe { d.changed.free() }
	}
	d = SchemaDiff{}
}

fn is_widening(from FieldKind, to FieldKind) bool {
	return match from {
		.i8_t { to in [.i16_t, .i32_t, .i64_t] }
		.i16_t { to in [.i32_t, .i64_t] }
		.i32_t { to == .i64_t }
		.u8_t { to in [.u16_t, .u32_t, .u64_t] }
		.u16_t { to in [.u32_t, .u64_t] }
		.u32_t { to == .u64_t }
		.f32_t { to == .f64_t }
		else { false }
	}
}

fn default_equal(a ScalarDefault, b ScalarDefault) bool {
	if a.kind != b.kind {
		return false
	}
	return match a.kind {
		.none_default { true }
		.bool_val { a.bool_v == b.bool_v }
		.i64_val { a.i64_v == b.i64_v }
		.u64_val { a.u64_v == b.u64_v }
		.f64_val { f64_bits(a.f64_v) == f64_bits(b.f64_v) }
	}
}

fn fields_equal(a OwnedField, b OwnedField) bool {
	return a.id == b.id && a.name == b.name && a.kind == b.kind && a.requirement == b.requirement
		&& a.max_bytes == b.max_bytes && default_equal(a.default_val, b.default_val)
}

// check_reader_reads_writer checks whether reader can safely read data produced by writer.
fn check_reader_reads_writer(reader &Schema, writer &Schema, evo TypeEvolutionPolicy, mut issues []CompatibilityIssue) {
	mut ri := 0
	mut wi := 0
	for ri < reader.fields.len && wi < writer.fields.len {
		rf := reader.fields[ri]
		wf := writer.fields[wi]
		if rf.id < wf.id {
			if rf.requirement == .required && rf.default_val.kind == .none_default {
				issues << CompatibilityIssue{
					field_id: rf.id
					code:     err_invalid_field
					message:  'required reader field missing in writer without default'
				}
			}
			ri++
		} else if wf.id < rf.id {
			wi++
		} else {
			if rf.name != wf.name {
				issues << CompatibilityIssue{
					field_id: rf.id
					code:     err_invalid_field
					message:  'field name mismatch for matching field id'
				}
			}
			if rf.kind != wf.kind {
				if !(evo == .allow_widening && is_widening(wf.kind, rf.kind)) {
					issues << CompatibilityIssue{
						field_id: rf.id
						code:     err_invalid_field
						message:  'incompatible field type evolution'
					}
				}
			}
			if (wf.requirement == .optional || wf.requirement == .deprecated)
				&& rf.requirement == .required && rf.default_val.kind == .none_default {
				issues << CompatibilityIssue{
					field_id: rf.id
					code:     err_invalid_field
					message:  'cannot tighten optional/deprecated field to required without default'
				}
			}
			if rf.max_bytes > 0 && (wf.max_bytes == 0 || rf.max_bytes < wf.max_bytes) {
				issues << CompatibilityIssue{
					field_id: rf.id
					code:     err_invalid_field
					message:  'cannot tighten max_bytes constraint for reader'
				}
			}
			ri++
			wi++
		}
	}
	for ri < reader.fields.len {
		rf := reader.fields[ri]
		if rf.requirement == .required && rf.default_val.kind == .none_default {
			issues << CompatibilityIssue{
				field_id: rf.id
				code:     err_invalid_field
				message:  'required reader field missing in writer without default'
			}
		}
		ri++
	}
}

// compatible evaluates directional structural/value compatibility between s (new) and old.
pub fn (s &Schema) compatible(old &Schema, direction CompatibilityDirection, evo TypeEvolutionPolicy) !CompatibilityReport {
	if !s.initialized || !old.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized schema')
	}
	if direction == .unset || evo == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'unset compatibility or evolution policy')
	}
	max_issues := (s.fields.len + old.fields.len) * 4
	mut issues := []CompatibilityIssue{cap: max_issues}
	if direction == .backward || direction == .full {
		check_reader_reads_writer(s, old, evo, mut issues)
	}
	if direction == .forward || direction == .full {
		check_reader_reads_writer(old, s, evo, mut issues)
	}
	return CompatibilityReport{
		initialized: true
		issues:      issues
	}
}

// diff computes added, removed, and changed field IDs between old and s (new).
pub fn (s &Schema) diff(old &Schema) !SchemaDiff {
	if !s.initialized || !old.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized schema')
	}
	min_len := if s.fields.len < old.fields.len { s.fields.len } else { old.fields.len }
	mut added := []u32{cap: s.fields.len}
	mut removed := []u32{cap: old.fields.len}
	mut changed := []u32{cap: min_len}
	mut ni := 0
	mut oi := 0
	for ni < s.fields.len && oi < old.fields.len {
		nf := s.fields[ni]
		old_f := old.fields[oi]
		if nf.id < old_f.id {
			added << nf.id
			ni++
		} else if old_f.id < nf.id {
			removed << old_f.id
			oi++
		} else {
			if !fields_equal(nf, old_f) {
				changed << nf.id
			}
			ni++
			oi++
		}
	}
	for ni < s.fields.len {
		added << s.fields[ni].id
		ni++
	}
	for oi < old.fields.len {
		removed << old.fields[oi].id
		oi++
	}
	return SchemaDiff{
		initialized: true
		added:       added
		removed:     removed
		changed:     changed
	}
}

// validate_schema_report emits structured base.validate.Violation entries without mutating s.
pub fn validate_schema_report(s &Schema, mut report validate.Report) ! {
	if !s.initialized {
		report.add('schema', err_uninitialized, 'uninitialized schema')!
		return
	}
	s.lim.validate() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		report.add('schema.limits', err_invalid_limits, 'invalid schema limits')!
		return
	}
	s.ver.validate() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		report.add('schema.version', err_invalid_version, 'invalid schema version')!
	}
	if !is_valid_schema_name(s.schema_name, s.lim.max_name_bytes) {
		report.add('schema.name', err_invalid_name, 'invalid schema name')!
	}
	if s.fields.len > s.lim.max_fields {
		report.add('schema.fields', err_limit_exceeded, 'field count exceeds max_fields')!
	}
	mut prev_id := u32(0)
	for i, f in s.fields {
		if f.id == 0 || f.id <= prev_id {
			report.add('schema.fields.id', err_invalid_field, 'invalid or unsorted field id')!
		}
		prev_id = f.id
		if !is_valid_schema_name(f.name, s.lim.max_name_bytes) {
			report.add('schema.fields.name', err_invalid_field, 'invalid field name')!
		}
		if f.kind == .unset || int(f.kind) < 1 || int(f.kind) > 13 {
			report.add('schema.fields.kind', err_invalid_field, 'invalid field kind')!
		}
		if f.requirement == .unset || int(f.requirement) < 1 || int(f.requirement) > 3 {
			report.add('schema.fields.requirement', err_invalid_field, 'invalid field requirement')!
		}
		if f.max_bytes > 0 && f.kind != .bytes_t && f.kind != .string_t {
			report.add('schema.fields.max_bytes', err_invalid_field, 'max_bytes only allowed on bytes_t or string_t')!
		}
		validate_scalar_default(f.kind, f.default_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			report.add('schema.fields.default', err_invalid_field, 'invalid field default')!
		}
		for j := 0; j < i; j++ {
			if s.fields[j].name == f.name {
				report.add('schema.fields.name', err_duplicate_name, 'duplicate field name')!
				break
			}
		}
	}
}
