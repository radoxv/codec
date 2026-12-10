module schema

import base.errors

fn parse_positive_u32_from(s string, offset int) ?u32 {
	mut start := offset
	mut end := s.len
	for start < end && (s[start] == ` ` || s[start] == `\t`) {
		start++
	}
	for end > start && (s[end - 1] == ` ` || s[end - 1] == `\t`) {
		end--
	}
	if start >= end {
		return none
	}
	mut val := u64(0)
	for i := start; i < end; i++ {
		b := s[i]
		if b < `0` || b > `9` {
			return none
		}
		val = val * 10 + u64(b - `0`)
		if val > u64(0xffffffff) {
			return none
		}
	}
	if val == 0 {
		return none
	}
	return u32(val)
}

fn parse_field_id_attr(attr string) ?u32 {
	prefix_short := 'FieldId:'
	prefix_qual := 'schema.FieldId:'
	if attr.starts_with(prefix_short) {
		return parse_positive_u32_from(attr, prefix_short.len)
	}
	if attr.starts_with(prefix_qual) {
		return parse_positive_u32_from(attr, prefix_qual.len)
	}
	return none
}

fn has_field_id_prefix(attr string) bool {
	return attr.starts_with('FieldId:') || attr.starts_with('schema.FieldId:')
		|| attr == 'FieldId' || attr == 'schema.FieldId'
}

// of constructs a Schema from struct T via compile-time reflection.
pub fn of[T](name string, version SchemaVersion, id_policy IdPolicy, limits SchemaLimits) !Schema {
	if id_policy == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'unset id policy')
	}
	limits.validate()!
	version.validate()!
	if !is_valid_schema_name(name, limits.max_name_bytes) {
		return errors.new_literal(err_invalid_name, .invalid_input, 'invalid schema name')
	}
	mut field_count := 0
	$for _ in T.fields {
		field_count++
	}
	if field_count > limits.max_fields {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'field count exceeds max_fields')
	}
	mut specs := []FieldSpec{cap: field_count}
	defer {
		unsafe { specs.free() }
	}
	mut decl_idx := u32(0)
	$for f in T.fields {
		decl_idx++
		mut kind := FieldKind.unset
		$if f.typ is bool {
			kind = .bool_t
		} $else $if f.typ is i8 {
			kind = .i8_t
		} $else $if f.typ is i16 {
			kind = .i16_t
		} $else $if f.typ is i32 {
			kind = .i32_t
		} $else $if f.typ is int {
			kind = .i32_t
		} $else $if f.typ is i64 {
			kind = .i64_t
		} $else $if f.typ is u8 {
			kind = .u8_t
		} $else $if f.typ is u16 {
			kind = .u16_t
		} $else $if f.typ is u32 {
			kind = .u32_t
		} $else $if f.typ is u64 {
			kind = .u64_t
		} $else $if f.typ is f32 {
			kind = .f32_t
		} $else $if f.typ is f64 {
			kind = .f64_t
		} $else $if f.typ is []u8 {
			kind = .bytes_t
		} $else $if f.typ is string {
			kind = .string_t
		} $else {
			return errors.new_literal(err_unsupported_type, .unsupported, 'unsupported struct field type')
		}
		mut is_optional := false
		mut has_id := false
		mut parsed_id := u32(0)
		for attr in f.attrs {
			if attr == 'optional' {
				is_optional = true
			} else if has_field_id_prefix(attr) {
				if has_id {
					return errors.new_literal(err_invalid_field, .invalid_input, 'duplicate FieldId attribute')
				}
				parsed_id = parse_field_id_attr(attr) or {
					return errors.new_literal(err_invalid_field, .invalid_input, 'invalid FieldId attribute')
				}
				has_id = true
			}
		}
		mut final_id := parsed_id
		if id_policy == .explicit_attr_only {
			if !has_id {
				return errors.new_literal(err_invalid_field, .invalid_input, 'missing FieldId attribute')
			}
		} else if !has_id {
			final_id = decl_idx
		}
		req := if is_optional { FieldRequirement.optional } else { FieldRequirement.required }
		specs << FieldSpec{
			id:          final_id
			name:        f.name
			kind:        kind
			requirement: req
		}
	}
	return new_schema(name, version, specs, limits)
}
