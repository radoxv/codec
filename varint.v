module codec

import base.errors

// encode_uvarint_into encodes v as canonical unsigned LEB128 into dst.
// Error-atomic: dst is untouched if dst.len is smaller than the encoded length.
pub fn encode_uvarint_into(v u64, mut dst []u8) !int {
	mut tmp := v
	mut needed := 1
	for tmp >= 0x80 {
		tmp >>= 7
		needed++
	}
	if dst.len < needed {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for uvarint')
	}
	mut val := v
	for i in 0 .. needed - 1 {
		dst[i] = u8((val & 0x7f) | 0x80)
		val >>= 7
	}
	dst[needed - 1] = u8(val & 0x7f)
	return needed
}

// Precomputed 256-entry SWAR metadata tables indexed by 8-bit continuation mask m:
// - varint_swar_meta1[m]: low nibble = terminating-byte count (0..8), high nibble = leading 1-bits (0..8)
// - varint_swar_meta2[m]: trailing 1-bits from bit 7 down (0..8)
const varint_swar_meta1 = [
	u8(8),
	23,
	7,
	38,
	7,
	22,
	6,
	53,
	7,
	22,
	6,
	37,
	6,
	21,
	5,
	68,
	7,
	22,
	6,
	37,
	6,
	21,
	5,
	52,
	6,
	21,
	5,
	36,
	5,
	20,
	4,
	83,
	7,
	22,
	6,
	37,
	6,
	21,
	5,
	52,
	6,
	21,
	5,
	36,
	5,
	20,
	4,
	67,
	6,
	21,
	5,
	36,
	5,
	20,
	4,
	51,
	5,
	20,
	4,
	35,
	4,
	19,
	3,
	98,
	7,
	22,
	6,
	37,
	6,
	21,
	5,
	52,
	6,
	21,
	5,
	36,
	5,
	20,
	4,
	67,
	6,
	21,
	5,
	36,
	5,
	20,
	4,
	51,
	5,
	20,
	4,
	35,
	4,
	19,
	3,
	82,
	6,
	21,
	5,
	36,
	5,
	20,
	4,
	51,
	5,
	20,
	4,
	35,
	4,
	19,
	3,
	66,
	5,
	20,
	4,
	35,
	4,
	19,
	3,
	50,
	4,
	19,
	3,
	34,
	3,
	18,
	2,
	113,
	7,
	22,
	6,
	37,
	6,
	21,
	5,
	52,
	6,
	21,
	5,
	36,
	5,
	20,
	4,
	67,
	6,
	21,
	5,
	36,
	5,
	20,
	4,
	51,
	5,
	20,
	4,
	35,
	4,
	19,
	3,
	82,
	6,
	21,
	5,
	36,
	5,
	20,
	4,
	51,
	5,
	20,
	4,
	35,
	4,
	19,
	3,
	66,
	5,
	20,
	4,
	35,
	4,
	19,
	3,
	50,
	4,
	19,
	3,
	34,
	3,
	18,
	2,
	97,
	6,
	21,
	5,
	36,
	5,
	20,
	4,
	51,
	5,
	20,
	4,
	35,
	4,
	19,
	3,
	66,
	5,
	20,
	4,
	35,
	4,
	19,
	3,
	50,
	4,
	19,
	3,
	34,
	3,
	18,
	2,
	81,
	5,
	20,
	4,
	35,
	4,
	19,
	3,
	50,
	4,
	19,
	3,
	34,
	3,
	18,
	2,
	65,
	4,
	19,
	3,
	34,
	3,
	18,
	2,
	49,
	3,
	18,
	2,
	33,
	2,
	17,
	1,
	128,
]!

const varint_swar_meta2 = [
	u8(0),
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	1,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	3,
	3,
	3,
	3,
	3,
	3,
	3,
	3,
	3,
	3,
	3,
	3,
	3,
	3,
	3,
	3,
	4,
	4,
	4,
	4,
	4,
	4,
	4,
	4,
	5,
	5,
	5,
	5,
	6,
	6,
	7,
	8,
]!

@[inline]
fn varint_load_u64_le(p &u8, off int) u64 {
	$if little_endian {
		mut v := u64(0)
		unsafe {
			C.memcpy(&v, p + off, 8)
		}
		return v
	} $else {
		unsafe {
			return u64(p[off]) | (u64(p[off + 1]) << 8) | (u64(p[off + 2]) << 16) | (u64(p[off + 3]) << 24) | (u64(p[off + 4]) << 32) | (u64(p[off + 5]) << 40) | (u64(p[off + 6]) << 48) | (u64(p[off + 7]) << 56)
		}
	}
}

// decode_uvarint decodes a canonical unsigned LEB128 integer from src, returning (value, bytes_consumed).
pub fn decode_uvarint(src []u8) !(u64, int) {
	n := src.len
	if n == 0 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF while decoding uvarint')
	}
	p := unsafe { &u8(src.data) }
	b0 := unsafe { p[0] }
	if b0 < 0x80 {
		return u64(b0), 1
	}
	if n == 1 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF while decoding uvarint')
	}
	b1 := unsafe { p[1] }
	if b1 < 0x80 {
		if b1 == 0 {
			return errors.new_literal(err_non_canonical_varint, .corrupt, 'non-canonical overlong uvarint')
		}
		return u64(b0 & 0x7f) | (u64(b1) << 7), 2
	}
	mut result := u64(b0 & 0x7f) | (u64(b1 & 0x7f) << 7)
	for i := 2; i < 9; i++ {
		if i >= n {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF while decoding uvarint')
		}
		b := unsafe { p[i] }
		if b < 0x80 {
			if b == 0 {
				return errors.new_literal(err_non_canonical_varint, .corrupt, 'non-canonical overlong uvarint')
			}
			return result | (u64(b) << u64(i * 7)), i + 1
		}
		result |= u64(b & 0x7f) << u64(i * 7)
	}
	if 9 >= n {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF while decoding uvarint')
	}
	b9 := unsafe { p[9] }
	if b9 == 0 {
		return errors.new_literal(err_non_canonical_varint, .corrupt, 'non-canonical overlong uvarint at byte 10')
	}
	if b9 > 1 {
		return errors.new_literal(err_varint_overflow, .corrupt, 'uvarint overflow at byte 10')
	}
	return result | (u64(1) << 63), 10
}

fn validate_u64_batch_swar(src []u8, max_count int) !(int, int) {
	n := src.len
	if max_count <= 0 || n == 0 {
		return 0, 0
	}
	p := unsafe { &u8(src.data) }
	t1 := unsafe { &u8(&varint_swar_meta1[0]) }
	t2 := unsafe { &u8(&varint_swar_meta2[0]) }
	mut pos := 0
	mut count := 0
	mut run := 0
	mut prev_hi := u64(0)
	for n - pos >= 8 && max_count - count >= 8 {
		w := varint_load_u64_le(p, pos)
		hi := w & u64(0x8080808080808080)
		if (hi | prev_hi) == 0 {
			pos += 8
			count += 8
			continue
		}
		z := ~((w & u64(0x7f7f7f7f7f7f7f7f)) + u64(0x7f7f7f7f7f7f7f7f)) & ~w & u64(0x8080808080808080)
		prev_cont := (hi << 8) | (prev_hi >> 56)
		if (z & prev_cont) != 0 {
			break
		}
		m := u8((hi * u64(0x0002040810204081)) >> 56)
		m1 := unsafe { t1[m] }
		lead := int(m1 >> 4)
		total_lead := run + lead
		b_check := unsafe { p[pos + (lead & 7)] }
		bad_over := u8(if total_lead > 9 { 1 } else { 0 })
		bad_b10 := u8(if total_lead == 9 { 1 } else { 0 }) & u8(if m != 0xff { 1 } else { 0 }) & u8(if b_check != 1 {
			1
		} else {
			0
		})
		if (bad_over | bad_b10) != 0 {
			break
		}
		count += int(m1 & 0x0f)
		run = if m == 0xff { run + 8 } else { int(unsafe { t2[m] }) }
		prev_hi = hi & u64(0x8000000000000000)
		pos += 8
	}
	if run > 0 {
		pos -= run
	}
	for count < max_count && pos < n {
		b0 := unsafe { p[pos] }
		if b0 < 0x80 {
			pos++
			count++
			continue
		}
		mut i := 1
		for {
			if i >= n - pos {
				return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF while decoding uvarint')
			}
			b := unsafe { p[pos + i] }
			if i == 9 {
				if b == 0 {
					return errors.new_literal(err_non_canonical_varint, .corrupt, 'non-canonical overlong uvarint at byte 10')
				}
				if b > 1 {
					return errors.new_literal(err_varint_overflow, .corrupt, 'uvarint overflow at byte 10')
				}
				pos += 10
				count++
				break
			}
			if b < 0x80 {
				if b == 0 {
					return errors.new_literal(err_non_canonical_varint, .corrupt, 'non-canonical overlong uvarint')
				}
				pos += i + 1
				count++
				break
			}
			i++
		}
	}
	return count, pos
}

fn validate_u32_batch_swar(src []u8, max_count int) !(int, int) {
	n := src.len
	if max_count <= 0 || n == 0 {
		return 0, 0
	}
	p := unsafe { &u8(src.data) }
	t1 := unsafe { &u8(&varint_swar_meta1[0]) }
	t2 := unsafe { &u8(&varint_swar_meta2[0]) }
	mut pos := 0
	mut count := 0
	mut run := 0
	mut prev_hi := u64(0)
	for n - pos >= 8 && max_count - count >= 8 {
		w := varint_load_u64_le(p, pos)
		hi := w & u64(0x8080808080808080)
		if (hi | prev_hi) == 0 {
			pos += 8
			count += 8
			continue
		}
		z := ~((w & u64(0x7f7f7f7f7f7f7f7f)) + u64(0x7f7f7f7f7f7f7f7f)) & ~w & u64(0x8080808080808080)
		prev_cont := (hi << 8) | (prev_hi >> 56)
		if (z & prev_cont) != 0 {
			break
		}
		m := u8((hi * u64(0x0002040810204081)) >> 56)
		// 0 <= run <= 4 invariant holds because any 5th consecutive continuation byte sets is_byte5 & gt0f_m != 0.
		prev4_bits := (u32(0x0f) >> u32(4 - run)) << u32(4 - run)
		hist := prev4_bits | (u32(m) << 4)
		is_byte5 := u8((hist & (hist >> 1) & (hist >> 2) & (hist >> 3)) & 0xff)
		hi_nib := w & u64(0xf0f0f0f0f0f0f0f0)
		gt0f_bits := (((hi_nib >> 4) + u64(0x7f7f7f7f7f7f7f7f)) & u64(0x8080808080808080))
		gt0f_m := u8((gt0f_bits * u64(0x0002040810204081)) >> 56)
		if (is_byte5 & gt0f_m) != 0 {
			break
		}
		m1 := unsafe { t1[m] }
		count += int(m1 & 0x0f)
		run = int(unsafe { t2[m] })
		prev_hi = hi & u64(0x8000000000000000)
		pos += 8
	}
	if run > 0 {
		pos -= run
	}
	for count < max_count && pos < n {
		b0 := unsafe { p[pos] }
		if b0 < 0x80 {
			pos++
			count++
			continue
		}
		mut i := 1
		for {
			if i >= n - pos {
				return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF while decoding u32 uvarint')
			}
			b := unsafe { p[pos + i] }
			if i == 4 {
				if b == 0 {
					return errors.new_literal(err_non_canonical_varint, .corrupt, 'non-canonical overlong u32 uvarint at byte 5')
				}
				if b > 0x0f {
					return errors.new_literal(err_varint_overflow, .corrupt, 'u32 uvarint overflow at byte 5')
				}
				pos += 5
				count++
				break
			}
			if b < 0x80 {
				if b == 0 {
					return errors.new_literal(err_non_canonical_varint, .corrupt, 'non-canonical overlong u32 uvarint')
				}
				pos += i + 1
				count++
				break
			}
			i++
		}
	}
	return count, pos
}

// decode_u64_batch_into decodes up to dst.len canonical unsigned LEB128 64-bit integers
// from src into dst, returning (values_decoded, bytes_consumed).
// Stops cleanly at dst.len values or clean EOF of src; rejects overlapping src/dst buffers.
// Error-atomic and zero-heap: dst is untouched if any varint in the batch is truncated,
// non-canonical, or overflows 64 bits.
pub fn decode_u64_batch_into(src []u8, mut dst []u64) !(int, int) {
	if dst.len == 0 || src.len == 0 {
		return 0, 0
	}
	dst_bytes := u64(dst.len) << 3
	if ranges_overlap_raw(src.data, u64(src.len), dst.data, dst_bytes) {
		return errors.new_literal(err_invalid_policy, .conflict, 'source and destination buffers overlap')
	}
	count, total_bytes := validate_u64_batch_swar(src, dst.len)!
	p := unsafe { &u8(src.data) }
	dp := unsafe { &u64(dst.data) }
	mut pos := 0
	mut out := 0
	for total_bytes - pos >= 8 && out < count {
		w := varint_load_u64_le(p, pos)
		hi := w & u64(0x8080808080808080)
		if hi == 0 && count - out >= 8 {
			unsafe {
				dp[out] = w & 0xff
				dp[out + 1] = (w >> 8) & 0xff
				dp[out + 2] = (w >> 16) & 0xff
				dp[out + 3] = (w >> 24) & 0xff
				dp[out + 4] = (w >> 32) & 0xff
				dp[out + 5] = (w >> 40) & 0xff
				dp[out + 6] = (w >> 48) & 0xff
				dp[out + 7] = w >> 56
			}
			pos += 8
			out += 8
			continue
		}
		if hi == u64(0x0080008000800080) && count - out >= 4 {
			unsafe {
				dp[out] = (w & 0x7f) | ((w & 0x7f00) >> 1)
				dp[out + 1] = ((w >> 16) & 0x7f) | (((w >> 16) & 0x7f00) >> 1)
				dp[out + 2] = ((w >> 32) & 0x7f) | (((w >> 32) & 0x7f00) >> 1)
				dp[out + 3] = ((w >> 48) & 0x7f) | (((w >> 48) & 0x7f00) >> 1)
			}
			pos += 8
			out += 4
			continue
		}
		if hi == u64(0x8080808080808080) {
			x := w & u64(0x7f7f7f7f7f7f7f7f)
			y := (x & u64(0x007f007f007f007f)) | ((x & u64(0x7f007f007f007f00)) >> 1)
			z := (y & u64(0x00003fff00003fff)) | ((y & u64(0x3fff00003fff0000)) >> 2)
			v := (z & u64(0x000000000fffffff)) | ((z & u64(0x0fffffff00000000)) >> 4)
			b8 := unsafe { p[pos + 8] }
			is10 := u64(b8 >> 7)
			unsafe {
				dp[out] = v | (u64(b8 & 0x7f) << 56) | (is10 << 63)
			}
			pos += 9 + int(is10)
			out++
			continue
		}
		if (w & 0x80) == 0 {
			unsafe {
				dp[out] = w & 0x7f
			}
			pos += 1
			out++
			continue
		}
		if (w & 0x8000) == 0 {
			unsafe {
				dp[out] = (w & 0x7f) | ((w & 0x7f00) >> 1)
			}
			pos += 2
			out++
			continue
		}
		if (w & 0x800000) == 0 {
			unsafe {
				dp[out] = (w & 0x7f) | ((w & 0x7f00) >> 1) | ((w & 0x7f0000) >> 2)
			}
			pos += 3
			out++
			continue
		}
		if (w & 0x80000000) == 0 {
			unsafe {
				dp[out] = (w & 0x7f) | ((w & 0x7f00) >> 1) | ((w & 0x7f0000) >> 2) | ((w & 0x7f000000) >> 3)
			}
			pos += 4
			out++
			continue
		}
		mut v := (w & 0x7f) | ((w & 0x7f00) >> 1) | ((w & 0x7f0000) >> 2) | ((w & 0x7f000000) >> 3)
		if (w & u64(0x8000000000)) == 0 {
			unsafe {
				dp[out] = v | ((w & u64(0x7f00000000)) >> 4)
			}
			pos += 5
			out++
			continue
		}
		v |= (w & u64(0x7f00000000)) >> 4
		if (w & u64(0x800000000000)) == 0 {
			unsafe {
				dp[out] = v | ((w & u64(0x7f0000000000)) >> 5)
			}
			pos += 6
			out++
			continue
		}
		v |= (w & u64(0x7f0000000000)) >> 5
		if (w & u64(0x80000000000000)) == 0 {
			unsafe {
				dp[out] = v | ((w & u64(0x7f000000000000)) >> 6)
			}
			pos += 7
			out++
			continue
		}
		v |= (w & u64(0x7f000000000000)) >> 6
		unsafe {
			dp[out] = v | ((w & u64(0x7f00000000000000)) >> 7)
		}
		pos += 8
		out++
	}
	for out < count {
		b0 := unsafe { p[pos] }
		if b0 < 0x80 {
			unsafe {
				dp[out] = u64(b0)
			}
			pos++
			out++
			continue
		}
		mut v := u64(b0 & 0x7f)
		mut i := 1
		for {
			b := unsafe { p[pos + i] }
			v |= u64(b & 0x7f) << u64(i * 7)
			i++
			if b < 0x80 {
				break
			}
		}
		unsafe {
			dp[out] = v
		}
		pos += i
		out++
	}
	return count, total_bytes
}

// decode_u32_batch_into decodes up to dst.len canonical unsigned LEB128 32-bit integers
// from src into dst, returning (values_decoded, bytes_consumed).
// Byte 5 enforces canonical 32-bit bounds (0x00 -> err_non_canonical_varint, >0x0f -> err_varint_overflow).
// Stops cleanly at dst.len values or clean EOF of src; rejects overlapping src/dst buffers.
// Error-atomic and zero-heap: dst is untouched on any error.
pub fn decode_u32_batch_into(src []u8, mut dst []u32) !(int, int) {
	if dst.len == 0 || src.len == 0 {
		return 0, 0
	}
	dst_bytes := u64(dst.len) << 2
	if ranges_overlap_raw(src.data, u64(src.len), dst.data, dst_bytes) {
		return errors.new_literal(err_invalid_policy, .conflict, 'source and destination buffers overlap')
	}
	count, total_bytes := validate_u32_batch_swar(src, dst.len)!
	p := unsafe { &u8(src.data) }
	dp := unsafe { &u32(dst.data) }
	mut pos := 0
	mut out := 0
	for total_bytes - pos >= 8 && out < count {
		w := varint_load_u64_le(p, pos)
		hi := w & u64(0x8080808080808080)
		if hi == 0 && count - out >= 8 {
			unsafe {
				dp[out] = u32(w & 0xff)
				dp[out + 1] = u32((w >> 8) & 0xff)
				dp[out + 2] = u32((w >> 16) & 0xff)
				dp[out + 3] = u32((w >> 24) & 0xff)
				dp[out + 4] = u32((w >> 32) & 0xff)
				dp[out + 5] = u32((w >> 40) & 0xff)
				dp[out + 6] = u32((w >> 48) & 0xff)
				dp[out + 7] = u32(w >> 56)
			}
			pos += 8
			out += 8
			continue
		}
		if hi == u64(0x0080008000800080) && count - out >= 4 {
			unsafe {
				dp[out] = u32((w & 0x7f) | ((w & 0x7f00) >> 1))
				dp[out + 1] = u32(((w >> 16) & 0x7f) | (((w >> 16) & 0x7f00) >> 1))
				dp[out + 2] = u32(((w >> 32) & 0x7f) | (((w >> 32) & 0x7f00) >> 1))
				dp[out + 3] = u32(((w >> 48) & 0x7f) | (((w >> 48) & 0x7f00) >> 1))
			}
			pos += 8
			out += 4
			continue
		}
		if (w & 0x80) == 0 {
			unsafe {
				dp[out] = u32(w & 0x7f)
			}
			pos += 1
			out++
			continue
		}
		if (w & 0x8000) == 0 {
			unsafe {
				dp[out] = u32((w & 0x7f) | ((w & 0x7f00) >> 1))
			}
			pos += 2
			out++
			continue
		}
		if (w & 0x800000) == 0 {
			unsafe {
				dp[out] = u32((w & 0x7f) | ((w & 0x7f00) >> 1) | ((w & 0x7f0000) >> 2))
			}
			pos += 3
			out++
			continue
		}
		if (w & 0x80000000) == 0 {
			unsafe {
				dp[out] = u32((w & 0x7f) | ((w & 0x7f00) >> 1) | ((w & 0x7f0000) >> 2) | ((w & 0x7f000000) >> 3))
			}
			pos += 4
			out++
			continue
		}
		unsafe {
			dp[out] = u32((w & 0x7f) | ((w & 0x7f00) >> 1) | ((w & 0x7f0000) >> 2) | ((w & 0x7f000000) >> 3) | ((w & u64(0x0f00000000)) >> 4))
		}
		pos += 5
		out++
	}
	for out < count {
		b0 := unsafe { p[pos] }
		if b0 < 0x80 {
			unsafe {
				dp[out] = u32(b0)
			}
			pos++
			out++
			continue
		}
		mut v := u32(b0 & 0x7f)
		mut i := 1
		for {
			b := unsafe { p[pos + i] }
			v |= u32(b & 0x7f) << u32(i * 7)
			i++
			if b < 0x80 {
				break
			}
		}
		unsafe {
			dp[out] = v
		}
		pos += i
		out++
	}
	return count, total_bytes
}

// encode_svarint_into encodes v using ZigZag + canonical unsigned LEB128 into dst.
// Error-atomic: dst is untouched if dst.len is smaller than the encoded length.
pub fn encode_svarint_into(v i64, mut dst []u8) !int {
	sign_mask := u64(0) - u64(if v < 0 { 1 } else { 0 })
	u := (u64(v) << 1) ^ sign_mask
	return encode_uvarint_into(u, mut dst)
}

// decode_svarint decodes a ZigZag + canonical LEB128 signed 64-bit integer from src.
pub fn decode_svarint(src []u8) !(i64, int) {
	u, n := decode_uvarint(src)!
	val := i64((u >> 1) ^ (u64(0) - (u & 1)))
	return val, n
}

fn uvarint_len(v u64) int {
	mut tmp := v
	mut needed := 1
	for tmp >= 0x80 {
		tmp >>= 7
		needed++
	}
	return needed
}
