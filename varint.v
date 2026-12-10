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

// decode_uvarint decodes a canonical unsigned LEB128 integer from src, returning (value, bytes_consumed).
pub fn decode_uvarint(src []u8) !(u64, int) {
	mut result := u64(0)
	for i in 0 .. max_varint_bytes {
		if i >= src.len {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF while decoding uvarint')
		}
		b := src[i]
		if i == 9 {
			if b == 0 {
				return errors.new_literal(err_non_canonical_varint, .corrupt, 'non-canonical overlong uvarint at byte 10')
			}
			if b > 1 {
				return errors.new_literal(err_varint_overflow, .corrupt, 'uvarint overflow at byte 10')
			}
			result |= u64(1) << 63
			return result, 10
		}
		if (b & 0x80) == 0 {
			if i > 0 && b == 0 {
				return errors.new_literal(err_non_canonical_varint, .corrupt, 'non-canonical overlong uvarint')
			}
			result |= u64(b) << (i * 7)
			return result, i + 1
		}
		result |= u64(b & 0x7f) << (i * 7)
	}
	return errors.new_literal(err_varint_overflow, .corrupt, 'uvarint exceeds max_varint_bytes')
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
