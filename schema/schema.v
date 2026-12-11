// Module schema provides authoritative schema descriptors, compile-time struct reflection,
// canonical order-independent SHA-256 fingerprinting, structural diffs, and directional
// schema compatibility checking.
module schema

import base.errors
import kernels.bytes

// Stable error codes for module codec.schema (30100..30199).
pub const err_invalid_policy = 30101
pub const err_invalid_limits = 30102
pub const err_invalid_version = 30103
pub const err_invalid_name = 30104
pub const err_invalid_field = 30105
pub const err_duplicate_id = 30106
pub const err_duplicate_name = 30107
pub const err_limit_exceeded = 30108
pub const err_uninitialized = 30109
pub const err_out_of_bounds = 30110
pub const err_unsupported_type = 30111

// SchemaVersion identifies a semantic schema version. Zero value 0.0.0 is invalid.
pub struct SchemaVersion {
pub:
	major u32
	minor u32
	patch u32
}

// validate rejects zero value 0.0.0 with err_invalid_version.
pub fn (v SchemaVersion) validate() ! {
	if v.major == 0 && v.minor == 0 && v.patch == 0 {
		return errors.new_literal(err_invalid_version, .invalid_input, 'schema version cannot be 0.0.0')
	}
}

// SchemaLimits configures explicit positive bounds for schema construction.
pub struct SchemaLimits {
pub:
	max_fields     int
	max_name_bytes int
}

// validate rejects non-positive limits with err_invalid_limits.
pub fn (l SchemaLimits) validate() ! {
	if l.max_fields <= 0 || l.max_name_bytes <= 0 {
		return errors.new_literal(err_invalid_limits, .invalid_input, 'schema limits must be > 0')
	}
}

// FieldKind defines the stable numeric wire/schema type tags for 0.1.0.
pub enum FieldKind {
	unset    = 0
	bool_t   = 1
	i8_t     = 2
	i16_t    = 3
	i32_t    = 4
	i64_t    = 5
	u8_t     = 6
	u16_t    = 7
	u32_t    = 8
	u64_t    = 9
	f32_t    = 10
	f64_t    = 11
	bytes_t  = 12
	string_t = 13
}

// FieldRequirement defines the stable numeric presence requirement tags.
pub enum FieldRequirement {
	unset      = 0
	required   = 1
	optional   = 2
	deprecated = 3
}

// DefaultKind identifies the union tag of ScalarDefault.
pub enum DefaultKind {
	none_default = 0
	bool_val     = 1
	i64_val      = 2
	u64_val      = 3
	f64_val      = 4
}

// ScalarDefault holds an optional 0-heap scalar default value.
pub struct ScalarDefault {
pub:
	kind   DefaultKind
	bool_v bool
	i64_v  i64
	u64_v  u64
	f64_v  f64
}

// FieldId is a compile-time attribute for explicit field IDs in schema.of[T]().
@[attribute]
pub struct FieldId {
pub:
	id int
}

// IdPolicy controls how schema.of[T]() assigns field IDs.
pub enum IdPolicy {
	unset
	explicit_attr_only
	declaration_order_1based
}

// CompatibilityDirection controls directional schema compatibility evaluation.
pub enum CompatibilityDirection {
	unset
	backward
	forward
	full
}

// TypeEvolutionPolicy controls whether safe numeric widening is permitted.
pub enum TypeEvolutionPolicy {
	unset
	exact_only
	allow_widening
}

// FieldSpec is an input descriptor for a single schema field (borrows caller name).
pub struct FieldSpec {
pub:
	id          u32
	name        string
	kind        FieldKind
	requirement FieldRequirement
	default_val ScalarDefault
	max_bytes   u64
}

// FieldView is a non-owning read-only descriptor view valid while its owning Schema lives.
pub struct FieldView {
pub:
	id          u32
	name        string
	kind        FieldKind
	requirement FieldRequirement
	default_val ScalarDefault
	max_bytes   u64
}

struct OwnedField {
	id          u32
	name        string
	kind        FieldKind
	requirement FieldRequirement
	default_val ScalarDefault
	max_bytes   u64
}

// Schema is an immutable-after-construction descriptor owning its field names.
// Single owner; call destroy() idempotently under -gc none.
pub struct Schema {
	schema_name string
	ver         SchemaVersion
	lim         SchemaLimits
	initialized bool
mut:
	fields []OwnedField
}

@[inline]
fn f64_bits(v f64) u64 {
	mut bits := u64(0)
	unsafe {
		vmemcpy(&bits, &v, 8)
	}
	return bits
}

@[inline]
fn is_finite_f64(v f64) bool {
	return (f64_bits(v) & u64(0x7ff0000000000000)) != u64(0x7ff0000000000000)
}

fn is_valid_schema_name(s string, max_bytes int) bool {
	if s == '' || s.len > max_bytes {
		return false
	}
	for i := 0; i < s.len; i++ {
		b := s[i]
		if b < 0x20 || b == 0x7f {
			return false
		}
	}
	view := unsafe { s.str.vbytes(s.len) }
	bytes.validate_utf8(view) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return false
	}
	return true
}

fn validate_scalar_default(kind FieldKind, d ScalarDefault) ! {
	match d.kind {
		.none_default {
			return
		}
		.bool_val {
			if kind != .bool_t {
				return errors.new_literal(err_invalid_field, .invalid_input, 'bool default requires bool_t field')
			}
		}
		.i64_val {
			match kind {
				.i8_t {
					if d.i64_v < -128 || d.i64_v > 127 {
						return errors.new_literal(err_invalid_field, .invalid_input, 'i8 default out of range')
					}
				}
				.i16_t {
					if d.i64_v < -32768 || d.i64_v > 32767 {
						return errors.new_literal(err_invalid_field, .invalid_input, 'i16 default out of range')
					}
				}
				.i32_t {
					if d.i64_v < -2147483648 || d.i64_v > 2147483647 {
						return errors.new_literal(err_invalid_field, .invalid_input, 'i32 default out of range')
					}
				}
				.i64_t {}
				else {
					return errors.new_literal(err_invalid_field, .invalid_input, 'i64 default requires signed integer field')
				}
			}
		}
		.u64_val {
			match kind {
				.u8_t {
					if d.u64_v > 255 {
						return errors.new_literal(err_invalid_field, .invalid_input, 'u8 default out of range')
					}
				}
				.u16_t {
					if d.u64_v > 65535 {
						return errors.new_literal(err_invalid_field, .invalid_input, 'u16 default out of range')
					}
				}
				.u32_t {
					if d.u64_v > 4294967295 {
						return errors.new_literal(err_invalid_field, .invalid_input, 'u32 default out of range')
					}
				}
				.u64_t {}
				else {
					return errors.new_literal(err_invalid_field, .invalid_input, 'u64 default requires unsigned integer field')
				}
			}
		}
		.f64_val {
			if kind != .f32_t && kind != .f64_t {
				return errors.new_literal(err_invalid_field, .invalid_input, 'f64 default requires float field')
			}
			if !is_finite_f64(d.f64_v) {
				return errors.new_literal(err_invalid_field, .invalid_input, 'float default must be finite')
			}
			if kind == .f32_t
				&& (d.f64_v < -3.4028234663852886e+38 || d.f64_v > 3.4028234663852886e+38) {
				return errors.new_literal(err_invalid_field, .invalid_input, 'f32 default out of range')
			}
		}
	}
}

fn destroy_owned_fields(mut owned []OwnedField) {
	for i in 0 .. owned.len {
		if owned[i].name.len > 0 {
			unsafe { owned[i].name.free() }
		}
	}
	if owned.cap > 0 {
		unsafe { owned.free() }
	}
}

fn sort_owned_fields_by_id(mut owned []OwnedField) {
	for i := 1; i < owned.len; i++ {
		key := owned[i]
		mut j := i - 1
		for j >= 0 && owned[j].id > key.id {
			owned[j + 1] = owned[j]
			j--
		}
		owned[j + 1] = key
	}
}

// new_schema validates inputs and constructs an owned Schema with fields sorted by ascending id.
pub fn new_schema(name string, version SchemaVersion, fields []FieldSpec, limits SchemaLimits) !Schema {
	limits.validate()!
	version.validate()!
	if !is_valid_schema_name(name, limits.max_name_bytes) {
		return errors.new_literal(err_invalid_name, .invalid_input, 'invalid schema name')
	}
	if fields.len > limits.max_fields {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'field count exceeds max_fields')
	}
	mut owned := []OwnedField{cap: fields.len}
	for f in fields {
		if f.id == 0 {
			destroy_owned_fields(mut owned)
			return errors.new_literal(err_invalid_field, .invalid_input, 'field id must be > 0')
		}
		if f.kind == .unset || int(f.kind) < 1 || int(f.kind) > 13 {
			destroy_owned_fields(mut owned)
			return errors.new_literal(err_invalid_field, .invalid_input, 'invalid field kind')
		}
		if f.requirement == .unset || int(f.requirement) < 1 || int(f.requirement) > 3 {
			destroy_owned_fields(mut owned)
			return errors.new_literal(err_invalid_field, .invalid_input, 'invalid field requirement')
		}
		if !is_valid_schema_name(f.name, limits.max_name_bytes) {
			destroy_owned_fields(mut owned)
			return errors.new_literal(err_invalid_field, .invalid_input, 'invalid field name')
		}
		if f.max_bytes > 0 && f.kind != .bytes_t && f.kind != .string_t {
			destroy_owned_fields(mut owned)
			return errors.new_literal(err_invalid_field, .invalid_input, 'max_bytes only allowed on bytes_t or string_t')
		}
		validate_scalar_default(f.kind, f.default_val) or {
			destroy_owned_fields(mut owned)
			return err
		}
		for existing in owned {
			if existing.id == f.id {
				destroy_owned_fields(mut owned)
				return errors.new_literal(err_duplicate_id, .conflict, 'duplicate field id')
			}
			if existing.name == f.name {
				destroy_owned_fields(mut owned)
				return errors.new_literal(err_duplicate_name, .conflict, 'duplicate field name')
			}
		}
		owned << OwnedField{
			id:          f.id
			name:        if f.name.len > 0 { f.name.clone() } else { '' }
			kind:        f.kind
			requirement: f.requirement
			default_val: f.default_val
			max_bytes:   f.max_bytes
		}
	}
	sort_owned_fields_by_id(mut owned)
	return Schema{
		schema_name: name.clone()
		ver:         version
		lim:         limits
		initialized: true
		fields:      owned
	}
}

// is_valid reports whether s is initialized.
pub fn (s &Schema) is_valid() bool {
	return s.initialized
}

// name returns a borrowed view of the schema name.
pub fn (s &Schema) name() string {
	return s.schema_name
}

// version returns the schema version.
pub fn (s &Schema) version() SchemaVersion {
	return s.ver
}

// field_count returns the number of fields in s.
pub fn (s &Schema) field_count() int {
	return s.fields.len
}

// field looks up a field by name, returning a non-owning FieldView or none.
pub fn (s &Schema) field(name string) ?FieldView {
	if !s.initialized {
		return none
	}
	for f in s.fields {
		if f.name == name {
			return FieldView{
				id:          f.id
				name:        f.name
				kind:        f.kind
				requirement: f.requirement
				default_val: f.default_val
				max_bytes:   f.max_bytes
			}
		}
	}
	return none
}

// field_by_id looks up a field by numeric id, returning a non-owning FieldView or none.
pub fn (s &Schema) field_by_id(id u32) ?FieldView {
	if !s.initialized || id == 0 || s.fields.len == 0 {
		return none
	}
	mut lo := 0
	mut hi := s.fields.len - 1
	for lo <= hi {
		mid := lo + (hi - lo) / 2
		f := s.fields[mid]
		if f.id == id {
			return FieldView{
				id:          f.id
				name:        f.name
				kind:        f.kind
				requirement: f.requirement
				default_val: f.default_val
				max_bytes:   f.max_bytes
			}
		}
		if f.id < id {
			lo = mid + 1
		} else {
			if mid == 0 {
				break
			}
			hi = mid - 1
		}
	}
	return none
}

// field_at returns a non-owning FieldView at canonical ascending-id index.
pub fn (s &Schema) field_at(index int) !FieldView {
	if !s.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized schema')
	}
	if index < 0 || index >= s.fields.len {
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'field index out of bounds')
	}
	f := s.fields[index]
	return FieldView{
		id:          f.id
		name:        f.name
		kind:        f.kind
		requirement: f.requirement
		default_val: f.default_val
		max_bytes:   f.max_bytes
	}
}

// destroy releases all owned memory idempotently under -gc none.
pub fn (mut s Schema) destroy() {
	if s.schema_name.len > 0 {
		unsafe { s.schema_name.free() }
	}
	for i in 0 .. s.fields.len {
		if s.fields[i].name.len > 0 {
			unsafe { s.fields[i].name.free() }
		}
	}
	if s.fields.cap > 0 {
		unsafe { s.fields.free() }
	}
	s = Schema{}
}
