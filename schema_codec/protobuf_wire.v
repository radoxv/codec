module schema_codec

import base.errors
import codec
import codec.schema
import kernels.bytes
import math

@[inline]
fn pb_uvarint_len(v u64) int {
	mut tmp := v
	mut needed := 1
	for tmp >= 0x80 {
		tmp >>= 7
		needed++
	}
	return needed
}

@[inline]
fn pb_svarint_len(v i64) int {
	sign_mask := u64(0) - u64(if v < 0 { 1 } else { 0 })
	u := (u64(v) << 1) ^ sign_mask
	return pb_uvarint_len(u)
}

@[inline]
fn pb_wire_type(k schema.FieldKind) u8 {
	return match k {
		.bool_t, .i8_t, .i16_t, .i32_t, .i64_t, .u8_t, .u16_t, .u32_t, .u64_t { u8(0) }
		.f64_t { u8(1) }
		.bytes_t, .string_t { u8(2) }
		.f32_t { u8(5) }
		.unset { u8(7) }
	}
}

fn pb_map_varint_err(err IError, determinism DeterminismPolicy) IError {
	code := err.code()
	errors.destroy_error_payload(err)
	unsafe {
		err.free()
	}
	if code == codec.err_non_canonical_varint && determinism == .canonical {
		return errors.new_literal(err_non_canonical, .corrupt, 'non-canonical varint in protobuf wire')
	}
	return errors.new_literal(err_corrupt_wire, .corrupt, 'corrupt varint in protobuf wire')
}

fn pb_validate_unknown_canonical(u OwnedUnknownField) ! {
	if u.raw.len == 0 {
		return errors.new_literal(err_non_canonical, .corrupt, 'empty unknown protobuf field')
	}
	tag, tag_n := codec.decode_uvarint(u.raw) or {
		return pb_map_varint_err(err, .canonical)
	}
	fid := tag >> 3
	wt := u8(tag & 0x07)
	if fid != u64(u.field_id) || wt != u.wire_type {
		return errors.new_literal(err_corrupt_wire, .corrupt, 'unknown protobuf field metadata mismatch')
	}
	mut pos := tag_n
	match wt {
		0 {
			_, vn := codec.decode_uvarint(u.raw[pos..]) or {
				return pb_map_varint_err(err, .canonical)
			}
			pos += vn
		}
		1 {
			pos += 8
		}
		2 {
			ln, ln_n := codec.decode_uvarint(u.raw[pos..]) or {
				return pb_map_varint_err(err, .canonical)
			}
			pos += ln_n
			if ln > u64(u.raw.len - pos) {
				return errors.new_literal(err_corrupt_wire, .corrupt, 'truncated unknown protobuf bytes')
			}
			pos += int(ln)
		}
		5 {
			pos += 4
		}
		else {
			return errors.new_literal(err_corrupt_wire, .corrupt, 'invalid wire type in unknown protobuf field')
		}
	}
	if pos != u.raw.len {
		return errors.new_literal(err_corrupt_wire, .corrupt, 'trailing bytes in unknown protobuf field')
	}
}

fn pb_field_encoded_len(cf CompiledField, rv RecordValue) int {
	tag := (u64(cf.id) << 3) | u64(pb_wire_type(cf.kind))
	tag_len := pb_uvarint_len(tag)
	return match cf.kind {
		.bool_t {
			tag_len + 1
		}
		.u8_t, .u16_t, .u32_t, .u64_t {
			tag_len + pb_uvarint_len(rv.u64_v)
		}
		.i8_t, .i16_t, .i32_t, .i64_t {
			tag_len + pb_svarint_len(rv.i64_v)
		}
		.f32_t {
			tag_len + 4
		}
		.f64_t {
			tag_len + 8
		}
		.bytes_t {
			tag_len + pb_uvarint_len(u64(rv.bytes_v.len)) + rv.bytes_v.len
		}
		.string_t {
			tag_len + pb_uvarint_len(u64(rv.str_v.len)) + rv.str_v.len
		}
		.unset {
			tag_len
		}
	}
}

struct PbEmitEntry {
	field_id   u32
	is_unknown bool
	idx        int
}

fn sort_pb_emit_entries(mut entries []PbEmitEntry) {
	for i := 1; i < entries.len; i++ {
		key := entries[i]
		mut j := i - 1
		for j >= 0 && entries[j].field_id > key.field_id {
			entries[j + 1] = entries[j]
			j--
		}
		entries[j + 1] = key
	}
}

fn measure_protobuf_record(c &CompiledCodec, rec &Record) !int {
	mut total := u64(0)
	for i := 0; i < c.fields.len; i++ {
		if rec.values[i].is_set {
			total += u64(pb_field_encoded_len(c.fields[i], rec.values[i]))
			if total > c.limits.max_frame_bytes {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'encoded protobuf record exceeds max_frame_bytes')
			}
		}
	}
	if c.unknown == .preserve {
		for i := 0; i < rec.unknowns.len; i++ {
			if c.determinism == .canonical {
				pb_validate_unknown_canonical(rec.unknowns[i])!
			}
			total += u64(rec.unknowns[i].raw.len)
			if total > c.limits.max_frame_bytes {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'encoded protobuf record exceeds max_frame_bytes')
			}
		}
	}
	if total > u64(max_int) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'encoded protobuf record exceeds max_int')
	}
	return int(total)
}

fn write_pb_known_field(cf CompiledField, rv RecordValue, mut dst []u8, pos int) !int {
	mut p := pos
	tag := (u64(cf.id) << 3) | u64(pb_wire_type(cf.kind))
	mut sub_tag := unsafe { dst[p..] }
	p += codec.encode_uvarint_into(tag, mut sub_tag)!
	match cf.kind {
		.bool_t {
			dst[p] = if rv.bool_v { u8(1) } else { u8(0) }
			p++
		}
		.u8_t, .u16_t, .u32_t, .u64_t {
			mut sub_val := unsafe { dst[p..] }
			p += codec.encode_uvarint_into(rv.u64_v, mut sub_val)!
		}
		.i8_t, .i16_t, .i32_t, .i64_t {
			mut sub_val := unsafe { dst[p..] }
			p += codec.encode_svarint_into(rv.i64_v, mut sub_val)!
		}
		.f32_t {
			bits := math.f32_bits(f32(rv.f64_v))
			dst[p] = u8(bits & 0xff)
			dst[p + 1] = u8((bits >> 8) & 0xff)
			dst[p + 2] = u8((bits >> 16) & 0xff)
			dst[p + 3] = u8((bits >> 24) & 0xff)
			p += 4
		}
		.f64_t {
			bits := math.f64_bits(rv.f64_v)
			dst[p] = u8(bits & 0xff)
			dst[p + 1] = u8((bits >> 8) & 0xff)
			dst[p + 2] = u8((bits >> 16) & 0xff)
			dst[p + 3] = u8((bits >> 24) & 0xff)
			dst[p + 4] = u8((bits >> 32) & 0xff)
			dst[p + 5] = u8((bits >> 40) & 0xff)
			dst[p + 6] = u8((bits >> 48) & 0xff)
			dst[p + 7] = u8((bits >> 56) & 0xff)
			p += 8
		}
		.bytes_t {
			mut sub_len := unsafe { dst[p..] }
			p += codec.encode_uvarint_into(u64(rv.bytes_v.len), mut sub_len)!
			if rv.bytes_v.len > 0 {
				unsafe { vmemcpy(&dst[p], rv.bytes_v.data, rv.bytes_v.len) }
				p += rv.bytes_v.len
			}
		}
		.string_t {
			mut sub_len := unsafe { dst[p..] }
			p += codec.encode_uvarint_into(u64(rv.str_v.len), mut sub_len)!
			if rv.str_v.len > 0 {
				unsafe { vmemcpy(&dst[p], rv.str_v.str, rv.str_v.len) }
				p += rv.str_v.len
			}
		}
		.unset {}
	}
	return p
}

fn write_protobuf_record(c &CompiledCodec, rec &Record, mut dst []u8) !int {
	mut pos := 0
	if c.unknown == .preserve && rec.unknowns.len > 0 && c.determinism == .canonical {
		mut entries := []PbEmitEntry{cap: c.fields.len + rec.unknowns.len}
		defer {
			unsafe { entries.free() }
		}
		for i := 0; i < c.fields.len; i++ {
			if rec.values[i].is_set {
				entries << PbEmitEntry{
					field_id:   c.fields[i].id
					is_unknown: false
					idx:        i
				}
			}
		}
		for i := 0; i < rec.unknowns.len; i++ {
			entries << PbEmitEntry{
				field_id:   rec.unknowns[i].field_id
				is_unknown: true
				idx:        i
			}
		}
		sort_pb_emit_entries(mut entries)
		for e in entries {
			if e.is_unknown {
				raw := rec.unknowns[e.idx].raw
				if raw.len > 0 {
					unsafe { vmemcpy(&dst[pos], raw.data, raw.len) }
					pos += raw.len
				}
			} else {
				pos = write_pb_known_field(c.fields[e.idx], rec.values[e.idx], mut dst,
					pos)!
			}
		}
		return pos
	}

	for i := 0; i < c.fields.len; i++ {
		if rec.values[i].is_set {
			pos = write_pb_known_field(c.fields[i], rec.values[i], mut dst, pos)!
		}
	}
	if c.unknown == .preserve {
		for i := 0; i < rec.unknowns.len; i++ {
			raw := rec.unknowns[i].raw
			if raw.len > 0 {
				unsafe { vmemcpy(&dst[pos], raw.data, raw.len) }
				pos += raw.len
			}
		}
	}
	return pos
}

fn decode_protobuf_record(c &CompiledCodec, src []u8, mut values []RecordValue, mut unknowns []OwnedUnknownField) ! {
	mut pos := 0
	mut elem_count := 0
	mut prev_fid := u64(0)
	for pos < src.len {
		elem_count++
		if elem_count > c.limits.max_elements {
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'protobuf field count exceeds max_elements')
		}
		field_start := pos
		tag, tag_n := codec.decode_uvarint(src[pos..]) or {
			return pb_map_varint_err(err, c.determinism)
		}
		pos += tag_n
		fid := tag >> 3
		wt := u8(tag & 0x07)
		if fid == 0 || fid > 536870911 {
			return errors.new_literal(err_corrupt_wire, .corrupt, 'invalid protobuf field id')
		}
		if c.determinism == .canonical && prev_fid > 0 && fid < prev_fid {
			return errors.new_literal(err_non_canonical, .corrupt, 'out-of-order protobuf field id in canonical mode')
		}
		prev_fid = fid
		if wt == 3 || wt == 4 || wt == 6 || wt == 7 {
			return errors.new_literal(err_corrupt_wire, .corrupt, 'unsupported or deprecated protobuf wire type')
		}
		idx := find_compiled_field_index(c.fields, u32(fid))
		if idx >= 0 {
			if values[idx].is_set {
				return errors.new_literal(err_duplicate_field, .conflict, 'duplicate protobuf field')
			}
			cf := c.fields[idx]
			if wt != pb_wire_type(cf.kind) {
				return errors.new_literal(err_type_mismatch, .invalid_input, 'protobuf wire type mismatch')
			}
			match cf.kind {
				.bool_t {
					v, vn := codec.decode_uvarint(src[pos..]) or {
						return pb_map_varint_err(err, c.determinism)
					}
					pos += vn
					if v > 1 {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'invalid protobuf bool value')
					}
					values[idx].is_set = true
					values[idx].bool_v = v == 1
				}
				.u8_t, .u16_t, .u32_t, .u64_t {
					v, vn := codec.decode_uvarint(src[pos..]) or {
						return pb_map_varint_err(err, c.determinism)
					}
					pos += vn
					if !check_unsigned_range(cf.kind, v) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'protobuf unsigned integer out of field width')
					}
					values[idx].is_set = true
					values[idx].u64_v = v
				}
				.i8_t, .i16_t, .i32_t, .i64_t {
					v, vn := codec.decode_svarint(src[pos..]) or {
						return pb_map_varint_err(err, c.determinism)
					}
					pos += vn
					if !check_signed_range(cf.kind, v) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'protobuf signed integer out of field width')
					}
					values[idx].is_set = true
					values[idx].i64_v = v
				}
				.f32_t {
					if src.len - pos < 4 {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading protobuf f32')
					}
					bits := u32(src[pos]) | (u32(src[pos + 1]) << 8) | (u32(src[pos + 2]) << 16) | (u32(src[pos + 3]) << 24)
					pos += 4
					values[idx].is_set = true
					values[idx].f64_v = f64(math.f32_from_bits(bits))
				}
				.f64_t {
					if src.len - pos < 8 {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading protobuf f64')
					}
					bits := u64(src[pos]) | (u64(src[pos + 1]) << 8) | (u64(src[pos + 2]) << 16) | (u64(src[pos + 3]) << 24) | (u64(src[pos + 4]) << 32) | (u64(src[pos + 5]) << 40) | (u64(src[pos + 6]) << 48) | (u64(src[pos + 7]) << 56)
					pos += 8
					values[idx].is_set = true
					values[idx].f64_v = math.f64_from_bits(bits)
				}
				.bytes_t {
					ln_u64, ln_n := codec.decode_uvarint(src[pos..]) or {
						return pb_map_varint_err(err, c.determinism)
					}
					pos += ln_n
					if ln_u64 > c.limits.max_frame_bytes
						|| (cf.max_bytes > 0 && ln_u64 > cf.max_bytes) {
						return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'protobuf bytes length exceeds limit')
					}
					if ln_u64 > u64(src.len - pos) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading protobuf bytes')
					}
					n := int(ln_u64)
					cloned := if n > 0 { src[pos..pos + n].clone() } else { []u8{} }
					pos += n
					values[idx].is_set = true
					values[idx].bytes_v = cloned
				}
				.string_t {
					ln_u64, ln_n := codec.decode_uvarint(src[pos..]) or {
						return pb_map_varint_err(err, c.determinism)
					}
					pos += ln_n
					if ln_u64 > c.limits.max_string_bytes
						|| (cf.max_bytes > 0 && ln_u64 > cf.max_bytes) {
						return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'protobuf string length exceeds limit')
					}
					if ln_u64 > u64(src.len - pos) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading protobuf string')
					}
					n := int(ln_u64)
					if n > 0 {
						bytes.validate_utf8(src[pos..pos + n]) or {
							errors.destroy_error_payload(err)
							unsafe {
								err.free()
							}
							return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid UTF-8 in protobuf string')
						}
					}
					mut cloned := ''
					if n > 0 {
						cloned = unsafe { tos(&src[pos], n).clone() }
					}
					pos += n
					values[idx].is_set = true
					values[idx].str_v = cloned
				}
				.unset {}
			}
		} else {
			match wt {
				0 {
					_, vn := codec.decode_uvarint(src[pos..]) or {
						return pb_map_varint_err(err, c.determinism)
					}
					pos += vn
				}
				1 {
					if src.len - pos < 8 {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF skipping protobuf 64-bit unknown')
					}
					pos += 8
				}
				2 {
					ln_u64, ln_n := codec.decode_uvarint(src[pos..]) or {
						return pb_map_varint_err(err, c.determinism)
					}
					pos += ln_n
					if ln_u64 > c.limits.max_frame_bytes {
						return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'protobuf unknown bytes length exceeds limit')
					}
					if ln_u64 > u64(src.len - pos) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF skipping protobuf bytes unknown')
					}
					pos += int(ln_u64)
				}
				5 {
					if src.len - pos < 4 {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF skipping protobuf 32-bit unknown')
					}
					pos += 4
				}
				else {
					return errors.new_literal(err_corrupt_wire, .corrupt, 'invalid protobuf wire type')
				}
			}
			match c.unknown {
				.reject {
					return errors.new_literal(err_unknown_field, .invalid_input, 'unknown field in protobuf wire')
				}
				.ignore {}
				.preserve {
					if unknowns.len >= c.limits.max_elements {
						return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'unknown protobuf field count exceeds max_elements')
					}
					raw := src[field_start..pos].clone()
					push_unknown_field(mut unknowns, OwnedUnknownField{
						source_format: .protobuf_wire
						field_id:      u32(fid)
						wire_type:     wt
						raw:           raw
					}, c.limits.max_elements) or {
						unsafe { raw.free() }
						return err
					}
				}
				.unset {
					return errors.new_literal(err_invalid_policy, .invalid_input, 'unset unknown field policy')
				}
			}
		}
	}
}
