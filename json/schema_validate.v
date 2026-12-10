module json

import base.errors
import codec.schema
import math

fn validate_schema_field_value(doc &JsonDocument, fv JsonView, f schema.FieldView) ! {
	match f.kind {
		.bool_t {
			if fv.kind() != .bool_val {
				return errors.new_literal(err_type_mismatch, .invalid_input, 'expected bool field')
			}
		}
		.i8_t {
			val := fv.as_i64()!
			if val < -128 || val > 127 {
				return errors.new_literal(err_invalid_number, .corrupt, 'i8 out of range')
			}
		}
		.i16_t {
			val := fv.as_i64()!
			if val < -32768 || val > 32767 {
				return errors.new_literal(err_invalid_number, .corrupt, 'i16 out of range')
			}
		}
		.i32_t {
			val := fv.as_i64()!
			if val < -2147483648 || val > 2147483647 {
				return errors.new_literal(err_invalid_number, .corrupt, 'i32 out of range')
			}
		}
		.i64_t {
			_ = fv.as_i64()!
		}
		.u8_t {
			val := fv.as_u64()!
			if val > 255 {
				return errors.new_literal(err_invalid_number, .corrupt, 'u8 out of range')
			}
		}
		.u16_t {
			val := fv.as_u64()!
			if val > 65535 {
				return errors.new_literal(err_invalid_number, .corrupt, 'u16 out of range')
			}
		}
		.u32_t {
			val := fv.as_u64()!
			if val > 4294967295 {
				return errors.new_literal(err_invalid_number, .corrupt, 'u32 out of range')
			}
		}
		.u64_t {
			_ = fv.as_u64()!
		}
		.f32_t {
			val := fv.as_f64()!
			f32_val := f32(val)
			if math.is_nan(f64(f32_val)) || math.is_inf(f64(f32_val), 0) {
				return errors.new_literal(err_non_finite_float, .invalid_input, 'f32 out of range')
			}
		}
		.f64_t {
			_ = fv.as_f64()!
		}
		.string_t, .bytes_t {
			if fv.kind() != .string_val {
				return errors.new_literal(err_type_mismatch, .invalid_input, 'expected string field')
			}
			if f.max_bytes > 0 {
				node := doc.nodes[fv.idx]
				n := decoded_string_len(doc.input, node.start + 1, node.end - 1)
				if u64(n) > f.max_bytes {
					return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string field exceeds schema max_bytes')
				}
			}
		}
		.unset {
			return errors.new_literal(err_type_mismatch, .invalid_input, 'invalid schema field kind')
		}
	}
}

// validate_against_schema verifies a parsed JSON object against a canonical codec.schema.Schema.
pub fn validate_against_schema(doc &JsonDocument, s &schema.Schema, unknown UnknownFieldPolicy) ! {
	if !doc.is_valid() || !s.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized document or schema')
	}
	if unknown == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'unknown field policy cannot be unset')
	}
	root := doc.root()!
	if root.kind() != .object_val {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'expected json object for schema validation')
	}
	count := s.field_count()
	for i := 0; i < count; i++ {
		f := s.field_at(i)!
		fv := root.get(f.name) or {
			if f.requirement == .required {
				return errors.new_literal(err_type_mismatch, .invalid_input, 'missing required schema field')
			}
			continue
		}
		validate_schema_field_value(doc, fv, f)!
	}
	if unknown == .reject {
		parent := doc.nodes[root.idx]
		mut c := root.idx + 1
		for c < parent.skip_next {
			node := doc.nodes[c]
			if !node.superseded {
				mut found := false
				for i := 0; i < count; i++ {
					f := s.field_at(i)!
					if key_equals_unescaped(doc.input, node.key_start, node.key_end, f.name) {
						found = true
						break
					}
				}
				if !found {
					return errors.new_literal(err_type_mismatch, .invalid_input, 'unknown json field rejected by schema')
				}
			}
			c = node.skip_next
		}
	}
}
