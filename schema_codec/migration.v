module schema_codec

import base.errors
import codec.schema

// Migration is an explicit compiled evolution plan from a source Schema to a destination Schema.
// Single owner; call destroy() idempotently under -gc none.
pub struct Migration {
	src_fingerprint [32]u8
	dst_fingerprint [32]u8
	lossy           LossyPolicy
mut:
	initialized bool
	dropped_ids []u32
	dst_fields  []FieldMeta
}

fn is_widening_kind(from schema.FieldKind, to schema.FieldKind) bool {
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

fn free_migration_parts(mut dropped []u32, mut dst_fields []FieldMeta) {
	if dropped.cap > 0 {
		unsafe { dropped.free() }
	}
	if dst_fields.cap > 0 {
		unsafe { dst_fields.free() }
	}
}

// plan_migration validates compatibility and compiles a Migration from src to dst.
pub fn plan_migration(src &schema.Schema, dst &schema.Schema, lossy LossyPolicy, evo schema.TypeEvolutionPolicy) !Migration {
	if !src.is_valid() || !dst.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized source or destination schema')
	}
	if lossy == .unset || evo == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'migration policies must not be unset')
	}
	src_fp := src.fingerprint() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return errors.new_literal(err_schema_invalid, .invalid_input, 'failed to fingerprint source schema')
	}
	dst_fp := dst.fingerprint() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return errors.new_literal(err_schema_invalid, .invalid_input, 'failed to fingerprint destination schema')
	}

	src_n := src.field_count()
	dst_n := dst.field_count()
	mut dropped := []u32{cap: src_n}
	mut dst_fields := []FieldMeta{cap: dst_n}

	mut si := 0
	mut di := 0
	for si < src_n && di < dst_n {
		sf := src.field_at(si) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			free_migration_parts(mut dropped, mut dst_fields)
			return errors.new_literal(err_schema_invalid, .invalid_input, 'failed to read source schema field')
		}
		df := dst.field_at(di) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			free_migration_parts(mut dropped, mut dst_fields)
			return errors.new_literal(err_schema_invalid, .invalid_input, 'failed to read destination schema field')
		}
		if sf.id < df.id {
			if lossy == .forbid_lossy {
				free_migration_parts(mut dropped, mut dst_fields)
				return errors.new_literal(err_lossy_forbidden, .conflict, 'migration drops source field under forbid_lossy policy')
			}
			dropped << sf.id
			si++
		} else if df.id < sf.id {
			if df.requirement == .required && df.default_val.kind == .none_default {
				free_migration_parts(mut dropped, mut dst_fields)
				return errors.new_literal(err_incompatible_migration, .conflict, 'added required destination field has no default')
			}
			dst_fields << FieldMeta{
				id:          df.id
				kind:        df.kind
				requirement: df.requirement
				default_val: df.default_val
				max_bytes:   df.max_bytes
			}
			di++
		} else {
			if sf.kind != df.kind {
				if !(evo == .allow_widening && is_widening_kind(sf.kind, df.kind)) {
					free_migration_parts(mut dropped, mut dst_fields)
					return errors.new_literal(err_incompatible_migration, .conflict, 'incompatible field type evolution in migration')
				}
			}
			dst_fields << FieldMeta{
				id:          df.id
				kind:        df.kind
				requirement: df.requirement
				default_val: df.default_val
				max_bytes:   df.max_bytes
			}
			si++
			di++
		}
	}
	for si < src_n {
		sf := src.field_at(si) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			free_migration_parts(mut dropped, mut dst_fields)
			return errors.new_literal(err_schema_invalid, .invalid_input, 'failed to read source schema field')
		}
		if lossy == .forbid_lossy {
			free_migration_parts(mut dropped, mut dst_fields)
			return errors.new_literal(err_lossy_forbidden, .conflict, 'migration drops source field under forbid_lossy policy')
		}
		dropped << sf.id
		si++
	}
	for di < dst_n {
		df := dst.field_at(di) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			free_migration_parts(mut dropped, mut dst_fields)
			return errors.new_literal(err_schema_invalid, .invalid_input, 'failed to read destination schema field')
		}
		if df.requirement == .required && df.default_val.kind == .none_default {
			free_migration_parts(mut dropped, mut dst_fields)
			return errors.new_literal(err_incompatible_migration, .conflict, 'added required destination field has no default')
		}
		dst_fields << FieldMeta{
			id:          df.id
			kind:        df.kind
			requirement: df.requirement
			default_val: df.default_val
			max_bytes:   df.max_bytes
		}
		di++
	}

	return Migration{
		src_fingerprint: src_fp
		dst_fingerprint: dst_fp
		lossy:           lossy
		initialized:     true
		dropped_ids:     dropped
		dst_fields:      dst_fields
	}
}

// is_lossy reports whether this migration drops one or more source fields.
pub fn (m &Migration) is_lossy() bool {
	return m.initialized && m.dropped_ids.len > 0
}

// dropped_field_ids returns a borrowed view of dropped source field IDs.
pub fn (m &Migration) dropped_field_ids() []u32 {
	if !m.initialized {
		return []u32{}
	}
	return m.dropped_ids
}

// apply transforms old into a new Record conforming to the destination schema without mutating old.
pub fn (m &Migration) apply(old &Record) !Record {
	if !m.initialized || !old.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized migration or record')
	}
	if old.fingerprint != m.src_fingerprint {
		return errors.new_literal(err_schema_invalid, .invalid_input, 'record schema fingerprint does not match migration source')
	}
	if m.lossy == .forbid_lossy && old.unknown_count() > 0 {
		return errors.new_literal(err_lossy_forbidden, .conflict, 'cannot migrate record with preserved unknown fields under forbid_lossy policy')
	}

	mut fields := []FieldMeta{cap: m.dst_fields.len}
	for df in m.dst_fields {
		fields << df
	}
	mut values := []RecordValue{len: m.dst_fields.len}
	mut empty_unk := []OwnedUnknownField{}

	for di := 0; di < m.dst_fields.len; di++ {
		df := m.dst_fields[di]
		si := find_field_meta_index(old.fields, df.id)
		if si >= 0 && old.values[si].is_set {
			sf := old.fields[si]
			match df.kind {
				.bool_t {
					if sf.kind != .bool_t {
						destroy_record_parts(mut fields, mut values, mut empty_unk)
						return errors.new_literal(err_type_mismatch, .invalid_input, 'migration type mismatch for bool')
					}
					values[di].is_set = true
					values[di].bool_v = old.values[si].bool_v
				}
				.i8_t, .i16_t, .i32_t, .i64_t {
					if !is_signed_int_kind(sf.kind)
						|| !check_signed_range(df.kind, old.values[si].i64_v) {
						destroy_record_parts(mut fields, mut values, mut empty_unk)
						return errors.new_literal(err_type_mismatch, .invalid_input, 'migration type mismatch for signed integer')
					}
					values[di].is_set = true
					values[di].i64_v = old.values[si].i64_v
				}
				.u8_t, .u16_t, .u32_t, .u64_t {
					if !is_unsigned_int_kind(sf.kind)
						|| !check_unsigned_range(df.kind, old.values[si].u64_v) {
						destroy_record_parts(mut fields, mut values, mut empty_unk)
						return errors.new_literal(err_type_mismatch, .invalid_input, 'migration type mismatch for unsigned integer')
					}
					values[di].is_set = true
					values[di].u64_v = old.values[si].u64_v
				}
				.f32_t, .f64_t {
					if (sf.kind != .f32_t && sf.kind != .f64_t)
						|| (df.kind == .f32_t && !check_f32_finite_range(old.values[si].f64_v)) {
						destroy_record_parts(mut fields, mut values, mut empty_unk)
						return errors.new_literal(err_type_mismatch, .invalid_input, 'migration type mismatch for float')
					}
					values[di].is_set = true
					values[di].f64_v = if df.kind == .f32_t {
						f64(f32(old.values[si].f64_v))
					} else {
						old.values[si].f64_v
					}
				}
				.bytes_t {
					if sf.kind != .bytes_t {
						destroy_record_parts(mut fields, mut values, mut empty_unk)
						return errors.new_literal(err_type_mismatch, .invalid_input, 'migration type mismatch for bytes')
					}
					if df.max_bytes > 0 && u64(old.values[si].bytes_v.len) > df.max_bytes {
						destroy_record_parts(mut fields, mut values, mut empty_unk)
						return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'bytes length exceeds destination max_bytes')
					}
					values[di].is_set = true
					values[di].bytes_v = if old.values[si].bytes_v.len > 0 {
						old.values[si].bytes_v.clone()
					} else {
						[]u8{}
					}
				}
				.string_t {
					if sf.kind != .string_t {
						destroy_record_parts(mut fields, mut values, mut empty_unk)
						return errors.new_literal(err_type_mismatch, .invalid_input, 'migration type mismatch for string')
					}
					if df.max_bytes > 0 && u64(old.values[si].str_v.len) > df.max_bytes {
						destroy_record_parts(mut fields, mut values, mut empty_unk)
						return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string length exceeds destination max_bytes')
					}
					values[di].is_set = true
					values[di].str_v = if old.values[si].str_v != '' {
						old.values[si].str_v.clone()
					} else {
						''
					}
				}
				.unset {
					destroy_record_parts(mut fields, mut values, mut empty_unk)
					return errors.new_literal(err_schema_invalid, .invalid_input, 'invalid destination field kind')
				}
			}
		} else {
			match df.default_val.kind {
				.none_default {
					if df.requirement == .required {
						destroy_record_parts(mut fields, mut values, mut empty_unk)
						return errors.new_literal(err_missing_required, .invalid_input, 'missing required destination field without default')
					}
				}
				.bool_val {
					values[di].is_set = true
					values[di].bool_v = df.default_val.bool_v
				}
				.i64_val {
					values[di].is_set = true
					values[di].i64_v = df.default_val.i64_v
				}
				.u64_val {
					values[di].is_set = true
					values[di].u64_v = df.default_val.u64_v
				}
				.f64_val {
					values[di].is_set = true
					values[di].f64_v = if df.kind == .f32_t {
						f64(f32(df.default_val.f64_v))
					} else {
						df.default_val.f64_v
					}
				}
			}
		}
	}

	return Record{
		initialized: true
		fingerprint: m.dst_fingerprint
		fields:      fields
		values:      values
	}
}

// destroy releases all owned memory in Migration idempotently under -gc none.
pub fn (mut m Migration) destroy() {
	if !m.initialized {
		return
	}
	m.initialized = false
	if m.dropped_ids.cap > 0 {
		unsafe { m.dropped_ids.free() }
	}
	if m.dst_fields.cap > 0 {
		unsafe { m.dst_fields.free() }
	}
	m = Migration{}
}
