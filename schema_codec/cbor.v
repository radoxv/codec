module schema_codec

import base.errors
import codec
import kernels.bytes
import math

@[inline]
fn cbor_arg_len(arg u64) int {
	if arg <= 23 {
		return 1
	}
	if arg <= 0xff {
		return 2
	}
	if arg <= 0xffff {
		return 3
	}
	if arg <= 0xffffffff {
		return 5
	}
	return 9
}

fn cbor_write_head(major u8, arg u64, mut dst []u8, pos int) int {
	m := major << 5
	if arg <= 23 {
		dst[pos] = m | u8(arg)
		return pos + 1
	}
	if arg <= 0xff {
		dst[pos] = m | u8(24)
		dst[pos + 1] = u8(arg)
		return pos + 2
	}
	if arg <= 0xffff {
		dst[pos] = m | u8(25)
		dst[pos + 1] = u8((arg >> 8) & 0xff)
		dst[pos + 2] = u8(arg & 0xff)
		return pos + 3
	}
	if arg <= 0xffffffff {
		dst[pos] = m | u8(26)
		dst[pos + 1] = u8((arg >> 24) & 0xff)
		dst[pos + 2] = u8((arg >> 16) & 0xff)
		dst[pos + 3] = u8((arg >> 8) & 0xff)
		dst[pos + 4] = u8(arg & 0xff)
		return pos + 5
	}
	dst[pos] = m | u8(27)
	dst[pos + 1] = u8((arg >> 56) & 0xff)
	dst[pos + 2] = u8((arg >> 48) & 0xff)
	dst[pos + 3] = u8((arg >> 40) & 0xff)
	dst[pos + 4] = u8((arg >> 32) & 0xff)
	dst[pos + 5] = u8((arg >> 24) & 0xff)
	dst[pos + 6] = u8((arg >> 16) & 0xff)
	dst[pos + 7] = u8((arg >> 8) & 0xff)
	dst[pos + 8] = u8(arg & 0xff)
	return pos + 9
}

fn cbor_float_encode_plan(v f64) (u8, u64) {
	bits := math.f64_bits(v)
	exp_bits := bits & u64(0x7ff0000000000000)
	mant64 := bits & u64(0x000fffffffffffff)
	if exp_bits == u64(0x7ff0000000000000) {
		if mant64 != 0 {
			return u8(25), u64(0x7e00)
		}
		if (bits >> 63) != 0 {
			return u8(25), u64(0xfc00)
		}
		return u8(25), u64(0x7c00)
	}
	if (bits & u64(0x7fffffffffffffff)) == 0 {
		return u8(25), (bits >> 48) & u64(0x8000)
	}
	sign := (bits >> 48) & u64(0x8000)
	exp64 := int(exp_bits >> 52) - 1023
	if exp64 >= -14 && exp64 <= 15 {
		if (mant64 & u64(0x000003ffffffffff)) == 0 {
			h := sign | (u64(exp64 + 15) << 10) | (mant64 >> 42)
			return u8(25), h
		}
	} else if exp64 >= -24 && exp64 <= -15 {
		sig := u64(0x0010000000000000) | mant64
		shift := 28 - exp64
		mask := (u64(1) << shift) - 1
		if (sig & mask) == 0 {
			h := sign | (sig >> shift)
			return u8(25), h
		}
	}
	f32_v := f32(v)
	if math.f64_bits(f64(f32_v)) == bits {
		return u8(26), u64(math.f32_bits(f32_v))
	}
	return u8(27), bits
}

fn cbor_f16_to_f64(h u16) f64 {
	sign := u64(h & 0x8000) << 48
	exp := int((h >> 10) & 0x1f)
	mant := u64(h & 0x03ff)
	if exp == 0 {
		if mant == 0 {
			return math.f64_from_bits(sign)
		}
		mut m := mant
		mut e := -14
		for (m & u64(0x0400)) == 0 {
			m <<= 1
			e--
		}
		m &= u64(0x03ff)
		exp64 := u64(e + 1023) << 52
		mant64 := m << 42
		return math.f64_from_bits(sign | exp64 | mant64)
	}
	if exp == 31 {
		if mant == 0 {
			return math.f64_from_bits(sign | u64(0x7ff0000000000000))
		}
		return math.f64_from_bits(sign | u64(0x7ff8000000000000) | (mant << 42))
	}
	exp64 := u64(exp - 15 + 1023) << 52
	mant64 := mant << 42
	return math.f64_from_bits(sign | exp64 | mant64)
}

fn cbor_float_encoded_len(v f64) int {
	ai, _ := cbor_float_encode_plan(v)
	return match ai {
		25 { 3 }
		26 { 5 }
		else { 9 }
	}
}

fn cbor_write_float(v f64, mut dst []u8, pos int) int {
	ai, payload := cbor_float_encode_plan(v)
	dst[pos] = u8(0xe0) | ai
	if ai == 25 {
		dst[pos + 1] = u8((payload >> 8) & 0xff)
		dst[pos + 2] = u8(payload & 0xff)
		return pos + 3
	}
	if ai == 26 {
		dst[pos + 1] = u8((payload >> 24) & 0xff)
		dst[pos + 2] = u8((payload >> 16) & 0xff)
		dst[pos + 3] = u8((payload >> 8) & 0xff)
		dst[pos + 4] = u8(payload & 0xff)
		return pos + 5
	}
	dst[pos + 1] = u8((payload >> 56) & 0xff)
	dst[pos + 2] = u8((payload >> 48) & 0xff)
	dst[pos + 3] = u8((payload >> 40) & 0xff)
	dst[pos + 4] = u8((payload >> 32) & 0xff)
	dst[pos + 5] = u8((payload >> 24) & 0xff)
	dst[pos + 6] = u8((payload >> 16) & 0xff)
	dst[pos + 7] = u8((payload >> 8) & 0xff)
	dst[pos + 8] = u8(payload & 0xff)
	return pos + 9
}

fn cbor_field_encoded_len(cf CompiledField, rv RecordValue) int {
	key_len := cbor_arg_len(u64(cf.id))
	val_len := match cf.kind {
		.bool_t {
			1
		}
		.u8_t, .u16_t, .u32_t, .u64_t {
			cbor_arg_len(rv.u64_v)
		}
		.i8_t, .i16_t, .i32_t, .i64_t {
			if rv.i64_v >= 0 {
				cbor_arg_len(u64(rv.i64_v))
			} else {
				cbor_arg_len(u64(-(rv.i64_v + 1)))
			}
		}
		.f32_t, .f64_t {
			cbor_float_encoded_len(rv.f64_v)
		}
		.bytes_t {
			cbor_arg_len(u64(rv.bytes_v.len)) + rv.bytes_v.len
		}
		.string_t {
			cbor_arg_len(u64(rv.str_v.len)) + rv.str_v.len
		}
		.unset {
			0
		}
	}
	return key_len + val_len
}

fn measure_cbor_record(c &CompiledCodec, rec &Record, elem_count int) !int {
	mut total := u64(cbor_arg_len(u64(elem_count)))
	for i := 0; i < c.fields.len; i++ {
		if rec.values[i].is_set {
			total += u64(cbor_field_encoded_len(c.fields[i], rec.values[i]))
			if total > c.limits.max_frame_bytes {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'encoded cbor record exceeds max_frame_bytes')
			}
		}
	}
	if c.unknown == .preserve {
		mut skip_counter := CborSkipCounter{}
		for i := 0; i < rec.unknowns.len; i++ {
			u := rec.unknowns[i]
			end_pos := cbor_skip_item(u.raw, 0, 1, c.limits, c.determinism, mut skip_counter)!
			if end_pos != u.raw.len {
				return errors.new_literal(err_corrupt_wire, .corrupt, 'trailing bytes in unknown cbor item')
			}
			total += u64(cbor_arg_len(u64(u.field_id))) + u64(u.raw.len)
			if total > c.limits.max_frame_bytes {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'encoded cbor record exceeds max_frame_bytes')
			}
		}
	}
	if total > u64(max_int) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'encoded cbor record exceeds max_int')
	}
	return int(total)
}

fn write_cbor_known_field(cf CompiledField, rv RecordValue, mut dst []u8, pos int) int {
	mut p := cbor_write_head(0, u64(cf.id), mut dst, pos)
	match cf.kind {
		.bool_t {
			dst[p] = if rv.bool_v { u8(0xf5) } else { u8(0xf4) }
			p++
		}
		.u8_t, .u16_t, .u32_t, .u64_t {
			p = cbor_write_head(0, rv.u64_v, mut dst, p)
		}
		.i8_t, .i16_t, .i32_t, .i64_t {
			if rv.i64_v >= 0 {
				p = cbor_write_head(0, u64(rv.i64_v), mut dst, p)
			} else {
				p = cbor_write_head(1, u64(-(rv.i64_v + 1)), mut dst, p)
			}
		}
		.f32_t, .f64_t {
			p = cbor_write_float(rv.f64_v, mut dst, p)
		}
		.bytes_t {
			p = cbor_write_head(2, u64(rv.bytes_v.len), mut dst, p)
			if rv.bytes_v.len > 0 {
				unsafe { vmemcpy(&dst[p], rv.bytes_v.data, rv.bytes_v.len) }
				p += rv.bytes_v.len
			}
		}
		.string_t {
			p = cbor_write_head(3, u64(rv.str_v.len), mut dst, p)
			if rv.str_v.len > 0 {
				unsafe { vmemcpy(&dst[p], rv.str_v.str, rv.str_v.len) }
				p += rv.str_v.len
			}
		}
		.unset {}
	}
	return p
}

fn write_cbor_record(c &CompiledCodec, rec &Record, elem_count int, mut dst []u8) !int {
	mut pos := cbor_write_head(5, u64(elem_count), mut dst, 0)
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
				u := rec.unknowns[e.idx]
				pos = cbor_write_head(0, u64(u.field_id), mut dst, pos)
				if u.raw.len > 0 {
					unsafe { vmemcpy(&dst[pos], u.raw.data, u.raw.len) }
					pos += u.raw.len
				}
			} else {
				pos = write_cbor_known_field(c.fields[e.idx], rec.values[e.idx], mut dst,
					pos)
			}
		}
		return pos
	}

	for i := 0; i < c.fields.len; i++ {
		if rec.values[i].is_set {
			pos = write_cbor_known_field(c.fields[i], rec.values[i], mut dst, pos)
		}
	}
	if c.unknown == .preserve {
		for i := 0; i < rec.unknowns.len; i++ {
			u := rec.unknowns[i]
			pos = cbor_write_head(0, u64(u.field_id), mut dst, pos)
			if u.raw.len > 0 {
				unsafe { vmemcpy(&dst[pos], u.raw.data, u.raw.len) }
				pos += u.raw.len
			}
		}
	}
	return pos
}

fn cbor_read_head(src []u8, pos int, determinism DeterminismPolicy) !(u8, u8, u64, int) {
	if pos >= src.len {
		return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading cbor head')
	}
	ib := src[pos]
	major := ib >> 5
	ai := ib & 0x1f
	if ai <= 23 {
		return major, ai, u64(ai), pos + 1
	}
	if ai == 24 {
		if src.len - pos < 2 {
			return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading cbor 1-byte arg')
		}
		v := u64(src[pos + 1])
		if major == 7 && v < 32 {
			return errors.new_literal(err_corrupt_wire, .corrupt, 'invalid 1-byte cbor simple value < 32')
		}
		if determinism == .canonical && v <= 23 {
			return errors.new_literal(err_non_canonical, .corrupt, 'non-canonical 1-byte cbor integer')
		}
		return major, ai, v, pos + 2
	}
	if ai == 25 {
		if src.len - pos < 3 {
			return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading cbor 2-byte arg')
		}
		v := (u64(src[pos + 1]) << 8) | u64(src[pos + 2])
		if determinism == .canonical && major != 7 && v <= 0xff {
			return errors.new_literal(err_non_canonical, .corrupt, 'non-canonical 2-byte cbor integer')
		}
		return major, ai, v, pos + 3
	}
	if ai == 26 {
		if src.len - pos < 5 {
			return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading cbor 4-byte arg')
		}
		v := (u64(src[pos + 1]) << 24) | (u64(src[pos + 2]) << 16) | (u64(src[pos + 3]) << 8) | u64(src[pos + 4])
		if determinism == .canonical && major != 7 && v <= 0xffff {
			return errors.new_literal(err_non_canonical, .corrupt, 'non-canonical 4-byte cbor integer')
		}
		return major, ai, v, pos + 5
	}
	if ai == 27 {
		if src.len - pos < 9 {
			return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading cbor 8-byte arg')
		}
		v := (u64(src[pos + 1]) << 56) | (u64(src[pos + 2]) << 48) | (u64(src[pos + 3]) << 40) | (u64(src[pos + 4]) << 32) | (u64(src[pos + 5]) << 24) | (u64(src[pos + 6]) << 16) | (u64(src[pos + 7]) << 8) | u64(src[pos + 8])
		if determinism == .canonical && major != 7 && v <= 0xffffffff {
			return errors.new_literal(err_non_canonical, .corrupt, 'non-canonical 8-byte cbor integer')
		}
		return major, ai, v, pos + 9
	}
	if ai == 31 {
		return major, ai, u64(0), pos + 1
	}
	return errors.new_literal(err_corrupt_wire, .corrupt, 'reserved cbor additional info')
}

fn cbor_decode_float_value(ai u8, arg u64, determinism DeterminismPolicy) !f64 {
	mut val := f64(0.0)
	match ai {
		25 {
			val = cbor_f16_to_f64(u16(arg))
		}
		26 {
			val = f64(math.f32_from_bits(u32(arg)))
		}
		27 {
			val = math.f64_from_bits(arg)
		}
		else {
			return errors.new_literal(err_type_mismatch, .invalid_input, 'expected cbor float')
		}
	}
	if determinism == .canonical {
		exp_ai, exp_bits := cbor_float_encode_plan(val)
		if ai != exp_ai || arg != exp_bits {
			return errors.new_literal(err_non_canonical, .corrupt, 'non-canonical cbor float encoding')
		}
	}
	return val
}

struct CborSkipCounter {
mut:
	count int
}

fn cbor_skip_item(src []u8, pos int, depth int, limits codec.Limits, determinism DeterminismPolicy, mut counter CborSkipCounter) !int {
	eff_max_depth := if limits.max_nesting_depth < 256 { limits.max_nesting_depth } else { 256 }
	if depth > eff_max_depth {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'cbor nesting depth exceeds limit')
	}
	counter.count++
	if counter.count > limits.max_elements {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'cbor item count exceeds max_elements')
	}
	major, ai, arg, mut p := cbor_read_head(src, pos, determinism)!
	match major {
		0, 1 {
			if ai == 31 {
				return errors.new_literal(err_corrupt_wire, .corrupt, 'indefinite integer not allowed in cbor')
			}
			return p
		}
		2, 3 {
			if ai == 31 {
				if determinism == .canonical {
					return errors.new_literal(err_non_canonical, .corrupt, 'indefinite-length bytes/string forbidden in canonical cbor')
				}
				for {
					if p >= src.len {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF in indefinite cbor string')
					}
					if src[p] == 0xff {
						return p + 1
					}
					counter.count++
					if counter.count > limits.max_elements {
						return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'cbor chunk count exceeds max_elements')
					}
					cm, cai, carg, np := cbor_read_head(src, p, determinism)!
					if cm != major || cai == 31 {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'invalid chunk in indefinite cbor string')
					}
					if carg > limits.max_frame_bytes || carg > u64(src.len - np) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'cbor chunk out of bounds')
					}
					p = np + int(carg)
				}
			}
			if arg > limits.max_frame_bytes || arg > u64(src.len - p) {
				return errors.new_literal(err_corrupt_wire, .corrupt, 'cbor bytes/string out of bounds')
			}
			n := int(arg)
			if major == 3 && determinism == .canonical && n > 0 {
				bytes.validate_utf8(src[p..p + n]) or {
					errors.destroy_error(err)
					return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid UTF-8 in cbor text')
				}
			}
			return p + n
		}
		4 {
			if ai == 31 {
				if determinism == .canonical {
					return errors.new_literal(err_non_canonical, .corrupt, 'indefinite-length array forbidden in canonical cbor')
				}
				for {
					if p >= src.len {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF in indefinite cbor array')
					}
					if src[p] == 0xff {
						return p + 1
					}
					p = cbor_skip_item(src, p, depth + 1, limits, determinism, mut counter)!
				}
			}
			if arg > u64(limits.max_elements) {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'cbor array exceeds max_elements')
			}
			for i := u64(0); i < arg; i++ {
				p = cbor_skip_item(src, p, depth + 1, limits, determinism, mut counter)!
			}
			return p
		}
		5 {
			if ai == 31 {
				if determinism == .canonical {
					return errors.new_literal(err_non_canonical, .corrupt, 'indefinite-length map forbidden in canonical cbor')
				}
				for {
					if p >= src.len {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF in indefinite cbor map')
					}
					if src[p] == 0xff {
						return p + 1
					}
					p = cbor_skip_item(src, p, depth + 1, limits, determinism, mut counter)!
					p = cbor_skip_item(src, p, depth + 1, limits, determinism, mut counter)!
				}
			}
			if arg > u64(limits.max_elements) {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'cbor map exceeds max_elements')
			}
			mut prev_key_start := 0
			mut prev_key_end := 0
			for i := u64(0); i < arg; i++ {
				key_start := p
				p = cbor_skip_item(src, p, depth + 1, limits, determinism, mut counter)!
				key_end := p
				if determinism == .canonical {
					if i > 0 {
						prev_len := prev_key_end - prev_key_start
						cur_len := key_end - key_start
						if cur_len < prev_len {
							return errors.new_literal(err_non_canonical, .corrupt, 'non-canonical cbor map key order')
						}
						if cur_len == prev_len {
							mut cmp := 0
							for k := 0; k < cur_len; k++ {
								pb := src[prev_key_start + k]
								cb := src[key_start + k]
								if cb != pb {
									cmp = if cb < pb { -1 } else { 1 }
									break
								}
							}
							if cmp == 0 {
								return errors.new_literal(err_duplicate_field, .conflict, 'duplicate key in nested cbor map')
							}
							if cmp < 0 {
								return errors.new_literal(err_non_canonical, .corrupt, 'non-canonical cbor map key order')
							}
						}
					}
					prev_key_start = key_start
					prev_key_end = key_end
				}
				p = cbor_skip_item(src, p, depth + 1, limits, determinism, mut counter)!
			}
			return p
		}
		6 {
			if ai == 31 {
				return errors.new_literal(err_corrupt_wire, .corrupt, 'invalid cbor tag additional info')
			}
			return cbor_skip_item(src, p, depth + 1, limits, determinism, mut counter)
		}
		7 {
			if ai == 31 {
				return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected cbor break byte')
			}
			if ai == 25 || ai == 26 || ai == 27 {
				_ = cbor_decode_float_value(ai, arg, determinism)!
			}
			return p
		}
		else {
			return errors.new_literal(err_corrupt_wire, .corrupt, 'invalid cbor major type')
		}
	}
}

fn contains_u32(arr []u32, v u32) bool {
	for x in arr {
		if x == v {
			return true
		}
	}
	return false
}

fn push_u32_bounded(mut arr []u32, v u32, max_elements int) ! {
	if arr.len >= max_elements {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'unknown cbor field count exceeds max_elements')
	}
	if arr.len == arr.cap {
		mut new_cap := if arr.cap == 0 { 8 } else { arr.cap * 2 }
		if new_cap > max_elements {
			new_cap = max_elements
		}
		mut next := []u32{cap: new_cap}
		for i := 0; i < arr.len; i++ {
			next << arr[i]
		}
		if arr.cap > 0 {
			unsafe { arr.free() }
		}
		unsafe {
			arr = next
		}
	}
	arr << v
}

fn decode_cbor_record(c &CompiledCodec, src []u8, mut values []RecordValue, mut unknowns []OwnedUnknownField) ! {
	major, ai, map_len_u64, mut pos := cbor_read_head(src, 0, c.determinism)!
	if major != 5 {
		return errors.new_literal(err_corrupt_wire, .corrupt, 'cbor record must be a map')
	}
	is_indef := ai == 31
	if is_indef && c.determinism == .canonical {
		return errors.new_literal(err_non_canonical, .corrupt, 'indefinite-length cbor map forbidden in canonical mode')
	}
	if !is_indef && map_len_u64 > u64(c.limits.max_elements) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'cbor map entries exceed max_elements')
	}
	raw_bound := if is_indef { src.len / 2 } else { int(map_len_u64) }
	lim_cap := if c.limits.max_elements < 64 { c.limits.max_elements } else { 64 }
	init_seen_cap := if raw_bound < lim_cap { raw_bound } else { lim_cap }
	mut seen_unk := if init_seen_cap > 0 { []u32{cap: init_seen_cap} } else { []u32{} }
	defer {
		if seen_unk.cap > 0 {
			unsafe { seen_unk.free() }
		}
	}

	mut prev_fid := u64(0)
	mut has_prev_fid := false
	mut entry_idx := u64(0)
	mut skip_counter := CborSkipCounter{}
	for {
		if is_indef {
			if pos >= src.len {
				return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF in indefinite cbor map')
			}
			if src[pos] == 0xff {
				pos++
				break
			}
			if entry_idx >= u64(c.limits.max_elements) {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'cbor map entries exceed max_elements')
			}
		} else if entry_idx >= map_len_u64 {
			break
		}
		entry_idx++

		km, kai, karg, kpos := cbor_read_head(src, pos, c.determinism)!
		pos = kpos
		if km != 0 || kai == 31 || karg == 0 || karg > u64(0xffffffff) {
			return errors.new_literal(err_corrupt_wire, .corrupt, 'cbor map key must be positive u32 field_id')
		}
		if c.determinism == .canonical && has_prev_fid {
			if karg == prev_fid {
				return errors.new_literal(err_duplicate_field, .conflict, 'duplicate cbor field key')
			}
			if karg < prev_fid {
				return errors.new_literal(err_non_canonical, .corrupt, 'out-of-order cbor map key in canonical mode')
			}
		}
		prev_fid = karg
		has_prev_fid = true
		fid := u32(karg)
		idx := find_compiled_field_index(c.fields, fid)
		if idx >= 0 {
			if values[idx].is_set {
				return errors.new_literal(err_duplicate_field, .conflict, 'duplicate cbor field key')
			}
			cf := c.fields[idx]
			match cf.kind {
				.bool_t {
					if pos >= src.len {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading cbor bool')
					}
					b := src[pos]
					pos++
					if b == 0xf4 {
						values[idx].is_set = true
						values[idx].bool_v = false
					} else if b == 0xf5 {
						values[idx].is_set = true
						values[idx].bool_v = true
					} else {
						return errors.new_literal(err_type_mismatch, .invalid_input, 'expected cbor bool')
					}
				}
				.u8_t, .u16_t, .u32_t, .u64_t {
					vm, vai, varg, vpos := cbor_read_head(src, pos, c.determinism)!
					pos = vpos
					if vm != 0 || vai == 31 {
						return errors.new_literal(err_type_mismatch, .invalid_input, 'expected cbor unsigned integer')
					}
					if !check_unsigned_range(cf.kind, varg) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'cbor unsigned integer out of field width')
					}
					values[idx].is_set = true
					values[idx].u64_v = varg
				}
				.i8_t, .i16_t, .i32_t, .i64_t {
					vm, vai, varg, vpos := cbor_read_head(src, pos, c.determinism)!
					pos = vpos
					if vai == 31 || (vm != 0 && vm != 1) {
						return errors.new_literal(err_type_mismatch, .invalid_input, 'expected cbor signed integer')
					}
					mut sval := i64(0)
					if vm == 0 {
						if varg > u64(9223372036854775807) {
							return errors.new_literal(err_corrupt_wire, .corrupt, 'cbor positive integer overflows i64')
						}
						sval = i64(varg)
					} else {
						if varg > u64(9223372036854775807) {
							return errors.new_literal(err_corrupt_wire, .corrupt, 'cbor negative integer underflows i64')
						}
						sval = -i64(varg) - 1
					}
					if !check_signed_range(cf.kind, sval) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'cbor signed integer out of field width')
					}
					values[idx].is_set = true
					values[idx].i64_v = sval
				}
				.f32_t, .f64_t {
					vm, vai, varg, vpos := cbor_read_head(src, pos, c.determinism)!
					pos = vpos
					if vm != 7 {
						return errors.new_literal(err_type_mismatch, .invalid_input, 'expected cbor float')
					}
					fval := cbor_decode_float_value(vai, varg, c.determinism)!
					if cf.kind == .f32_t && !check_f32_finite_range(fval) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'cbor float out of f32 range')
					}
					values[idx].is_set = true
					values[idx].f64_v = if cf.kind == .f32_t { f64(f32(fval)) } else { fval }
				}
				.bytes_t {
					vm, vai, varg, vpos := cbor_read_head(src, pos, c.determinism)!
					pos = vpos
					if vm != 2 {
						return errors.new_literal(err_type_mismatch, .invalid_input, 'expected cbor bytes')
					}
					if vai == 31 {
						return errors.new_literal(err_non_canonical, .corrupt, 'indefinite-length cbor bytes not supported for field')
					}
					if varg > c.limits.max_frame_bytes
						|| (cf.max_bytes > 0 && varg > cf.max_bytes) {
						return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'cbor bytes length exceeds limit')
					}
					if varg > u64(src.len - pos) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading cbor bytes')
					}
					n := int(varg)
					cloned := if n > 0 { src[pos..pos + n].clone() } else { []u8{} }
					pos += n
					values[idx].is_set = true
					values[idx].bytes_v = cloned
				}
				.string_t {
					vm, vai, varg, vpos := cbor_read_head(src, pos, c.determinism)!
					pos = vpos
					if vm != 3 {
						return errors.new_literal(err_type_mismatch, .invalid_input, 'expected cbor string')
					}
					if vai == 31 {
						return errors.new_literal(err_non_canonical, .corrupt, 'indefinite-length cbor string not supported for field')
					}
					if varg > c.limits.max_string_bytes
						|| (cf.max_bytes > 0 && varg > cf.max_bytes) {
						return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'cbor string length exceeds limit')
					}
					if varg > u64(src.len - pos) {
						return errors.new_literal(err_corrupt_wire, .corrupt, 'unexpected EOF reading cbor string')
					}
					n := int(varg)
					if n > 0 {
						bytes.validate_utf8(src[pos..pos + n]) or {
							errors.destroy_error(err)
							return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid UTF-8 in cbor string')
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
			if contains_u32(seen_unk, fid) {
				return errors.new_literal(err_duplicate_field, .conflict, 'duplicate unknown cbor field key')
			}
			push_u32_bounded(mut seen_unk, fid, c.limits.max_elements)!
			item_start := pos
			pos = cbor_skip_item(src, item_start, 1, c.limits, c.determinism, mut skip_counter)!
			match c.unknown {
				.reject {
					return errors.new_literal(err_unknown_field, .invalid_input, 'unknown field in cbor map')
				}
				.ignore {}
				.preserve {
					if unknowns.len >= c.limits.max_elements {
						return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'unknown cbor field count exceeds max_elements')
					}
					mt := src[item_start] >> 5
					raw := src[item_start..pos].clone()
					push_unknown_field(mut unknowns, OwnedUnknownField{
						source_format: .cbor_rfc8949
						field_id:      fid
						wire_type:     mt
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
	if pos != src.len {
		return errors.new_literal(err_corrupt_wire, .corrupt, 'trailing bytes after cbor map')
	}
}
