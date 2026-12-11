module codec

import base.errors
import kernels.bytes
import math

// Reader is a non-owning bounded binary cursor over a caller-provided []u8 slice.
// Performs 0 heap allocations and has no destroy() method.
pub struct Reader {
	data   []u8
	endian Endianness
	limits Limits
mut:
	pos int
}

// new_reader constructs a bounded Reader over data with explicit endianness and validated limits.
pub fn new_reader(data []u8, endian Endianness, limits Limits) !Reader {
	validate_endianness(endian)!
	limits.validate()!
	return Reader{
		data:   data
		endian: endian
		limits: limits
		pos:    0
	}
}

// position returns the current byte offset of the cursor.
pub fn (r &Reader) position() int {
	return r.pos
}

// remaining returns the number of unread bytes available.
pub fn (r &Reader) remaining() int {
	return r.data.len - r.pos
}

// is_eof reports whether all input bytes have been consumed.
pub fn (r &Reader) is_eof() bool {
	return r.pos >= r.data.len
}

// seek moves the cursor to pos; fails atomically with err_out_of_bounds if pos < 0 or pos > len.
pub fn (mut r Reader) seek(pos int) ! {
	if pos < 0 || pos > r.data.len {
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'seek position out of bounds')
	}
	r.pos = pos
}

// skip advances the cursor by n bytes; fails atomically with err_out_of_bounds if n < 0 or n > remaining().
pub fn (mut r Reader) skip(n int) ! {
	if n < 0 || n > r.data.len - r.pos {
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'skip count out of bounds')
	}
	r.pos += n
}

// read_u8 reads a single unsigned byte.
pub fn (mut r Reader) read_u8() !u8 {
	if r.pos >= r.data.len {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading u8')
	}
	v := r.data[r.pos]
	r.pos++
	return v
}

// read_u16_le reads a 16-bit little-endian unsigned integer.
pub fn (mut r Reader) read_u16_le() !u16 {
	if r.data.len - r.pos < 2 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading u16_le')
	}
	v := u16(r.data[r.pos]) | (u16(r.data[r.pos + 1]) << 8)
	r.pos += 2
	return v
}

// read_u16_be reads a 16-bit big-endian unsigned integer.
pub fn (mut r Reader) read_u16_be() !u16 {
	if r.data.len - r.pos < 2 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading u16_be')
	}
	v := (u16(r.data[r.pos]) << 8) | u16(r.data[r.pos + 1])
	r.pos += 2
	return v
}

// read_u32_le reads a 32-bit little-endian unsigned integer.
pub fn (mut r Reader) read_u32_le() !u32 {
	if r.data.len - r.pos < 4 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading u32_le')
	}
	v := u32(r.data[r.pos]) | (u32(r.data[r.pos + 1]) << 8) | (u32(r.data[r.pos + 2]) << 16) | (u32(r.data[r.pos + 3]) << 24)
	r.pos += 4
	return v
}

// read_u32_be reads a 32-bit big-endian unsigned integer.
pub fn (mut r Reader) read_u32_be() !u32 {
	if r.data.len - r.pos < 4 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading u32_be')
	}
	v := (u32(r.data[r.pos]) << 24) | (u32(r.data[r.pos + 1]) << 16) | (u32(r.data[r.pos + 2]) << 8) | u32(r.data[r.pos + 3])
	r.pos += 4
	return v
}

// read_u64_le reads a 64-bit little-endian unsigned integer.
pub fn (mut r Reader) read_u64_le() !u64 {
	if r.data.len - r.pos < 8 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading u64_le')
	}
	v := u64(r.data[r.pos]) | (u64(r.data[r.pos + 1]) << 8) | (u64(r.data[r.pos + 2]) << 16) | (u64(r.data[r.pos + 3]) << 24) | (u64(r.data[r.pos + 4]) << 32) | (u64(r.data[r.pos + 5]) << 40) | (u64(r.data[r.pos + 6]) << 48) | (u64(r.data[r.pos + 7]) << 56)
	r.pos += 8
	return v
}

// read_u64_be reads a 64-bit big-endian unsigned integer.
pub fn (mut r Reader) read_u64_be() !u64 {
	if r.data.len - r.pos < 8 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading u64_be')
	}
	v := (u64(r.data[r.pos]) << 56) | (u64(r.data[r.pos + 1]) << 48) | (u64(r.data[r.pos + 2]) << 40) | (u64(r.data[r.pos + 3]) << 32) | (u64(r.data[r.pos + 4]) << 24) | (u64(r.data[r.pos + 5]) << 16) | (u64(r.data[r.pos + 6]) << 8) | u64(r.data[r.pos + 7])
	r.pos += 8
	return v
}

// read_u16 reads a 16-bit unsigned integer using the Reader's configured Endianness.
pub fn (mut r Reader) read_u16() !u16 {
	return match r.endian {
		.little { r.read_u16_le() }
		.big { r.read_u16_be() }
		.unset {
			errors.new_literal(err_invalid_policy, .invalid_input, 'endianness policy must not be unset')
		}
	}
}

// read_u32 reads a 32-bit unsigned integer using the Reader's configured Endianness.
pub fn (mut r Reader) read_u32() !u32 {
	return match r.endian {
		.little { r.read_u32_le() }
		.big { r.read_u32_be() }
		.unset {
			errors.new_literal(err_invalid_policy, .invalid_input, 'endianness policy must not be unset')
		}
	}
}

// read_u64 reads a 64-bit unsigned integer using the Reader's configured Endianness.
pub fn (mut r Reader) read_u64() !u64 {
	return match r.endian {
		.little { r.read_u64_le() }
		.big { r.read_u64_be() }
		.unset {
			errors.new_literal(err_invalid_policy, .invalid_input, 'endianness policy must not be unset')
		}
	}
}

// read_i16 reads a 16-bit signed integer using the Reader's configured Endianness.
pub fn (mut r Reader) read_i16() !i16 {
	v := r.read_u16()!
	return i16(v)
}

// read_i32 reads a 32-bit signed integer using the Reader's configured Endianness.
pub fn (mut r Reader) read_i32() !i32 {
	v := r.read_u32()!
	return i32(v)
}

// read_i64 reads a 64-bit signed integer using the Reader's configured Endianness.
pub fn (mut r Reader) read_i64() !i64 {
	v := r.read_u64()!
	return i64(v)
}

// read_f32 reads an IEEE 754 binary32 float using the Reader's configured Endianness.
pub fn (mut r Reader) read_f32() !f32 {
	bits := r.read_u32()!
	return math.f32_from_bits(bits)
}

// read_f64 reads an IEEE 754 binary64 float using the Reader's configured Endianness.
pub fn (mut r Reader) read_f64() !f64 {
	bits := r.read_u64()!
	return math.f64_from_bits(bits)
}

// read_uvarint reads a canonical unsigned LEB128 integer.
pub fn (mut r Reader) read_uvarint() !u64 {
	v, n := decode_uvarint(r.data[r.pos..])!
	r.pos += n
	return v
}

// read_svarint reads a ZigZag-encoded canonical signed LEB128 integer.
pub fn (mut r Reader) read_svarint() !i64 {
	v, n := decode_svarint(r.data[r.pos..])!
	r.pos += n
	return v
}

// read_bytes_view returns a non-owning slice of n bytes; rejects n < 0 and limit breaches.
pub fn (mut r Reader) read_bytes_view(n int) ![]u8 {
	if n < 0 {
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'negative byte view length')
	}
	if u64(n) > r.limits.max_frame_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'byte view length exceeds max_frame_bytes')
	}
	if n > r.data.len - r.pos {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading bytes view')
	}
	view := unsafe { r.data[r.pos..r.pos + n] }
	r.pos += n
	return view
}

// read_length_prefixed_view reads a uvarint length followed by that many bytes as a non-owning slice.
// Error-atomic: cursor is unchanged if the prefix, limit check, or payload fails.
pub fn (mut r Reader) read_length_prefixed_view() ![]u8 {
	len_u64, prefix_len := decode_uvarint(r.data[r.pos..])!
	if len_u64 > r.limits.max_frame_bytes || len_u64 > u64(max_int) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'length-prefixed view exceeds max_frame_bytes')
	}
	n := int(len_u64)
	if n > r.data.len - r.pos - prefix_len {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading length-prefixed view')
	}
	start := r.pos + prefix_len
	view := unsafe { r.data[start..start + n] }
	r.pos = start + n
	return view
}

// read_utf8_view validates n bytes as UTF-8 (allowing embedded NUL) and returns a non-owning string view.
// Error-atomic: cursor is unchanged on bounds, limit, EOF, or UTF-8 validation errors.
pub fn (mut r Reader) read_utf8_view(n int) !string {
	if n < 0 {
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'negative utf8 view length')
	}
	if u64(n) > r.limits.max_string_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'utf8 view length exceeds max_string_bytes')
	}
	if n > r.data.len - r.pos {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading utf8 view')
	}
	if n == 0 {
		return ''
	}
	slice := unsafe { r.data[r.pos..r.pos + n] }
	bytes.validate_utf8(slice) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid UTF-8 bytes in reader')
	}
	s := unsafe { tos(slice.data, slice.len) }
	r.pos += n
	return s
}
