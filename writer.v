module codec

import base.errors
import kernels.bytes
import math
import memory

// Writer is a non-owning bounded binary cursor over a caller-provided mutable []u8 slice.
// Performs 0 heap allocations and has no destroy() method.
pub struct Writer {
	endian Endianness
	limits Limits
mut:
	dst []u8
	pos int
}

// new_writer_into constructs a bounded Writer over dst with explicit endianness and validated limits.
pub fn new_writer_into(mut dst []u8, endian Endianness, limits Limits) !Writer {
	validate_endianness(endian)!
	limits.validate()!
	return Writer{
		endian: endian
		limits: limits
		dst:    dst
		pos:    0
	}
}

// written_len returns the number of bytes written so far.
pub fn (w &Writer) written_len() int {
	return w.pos
}

// remaining returns the number of bytes still available in dst.
pub fn (w &Writer) remaining() int {
	return w.dst.len - w.pos
}

// bytes_view returns a non-owning slice of the bytes written so far.
pub fn (w &Writer) bytes_view() []u8 {
	return w.dst[..w.pos]
}

// write_u8 writes a single unsigned byte.
pub fn (mut w Writer) write_u8(v u8) ! {
	if w.dst.len - w.pos < 1 {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for u8')
	}
	w.dst[w.pos] = v
	w.pos++
}

// write_u16_le writes a 16-bit little-endian unsigned integer.
pub fn (mut w Writer) write_u16_le(v u16) ! {
	if w.dst.len - w.pos < 2 {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for u16_le')
	}
	w.dst[w.pos] = u8(v & 0xff)
	w.dst[w.pos + 1] = u8((v >> 8) & 0xff)
	w.pos += 2
}

// write_u16_be writes a 16-bit big-endian unsigned integer.
pub fn (mut w Writer) write_u16_be(v u16) ! {
	if w.dst.len - w.pos < 2 {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for u16_be')
	}
	w.dst[w.pos] = u8((v >> 8) & 0xff)
	w.dst[w.pos + 1] = u8(v & 0xff)
	w.pos += 2
}

// write_u32_le writes a 32-bit little-endian unsigned integer.
pub fn (mut w Writer) write_u32_le(v u32) ! {
	if w.dst.len - w.pos < 4 {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for u32_le')
	}
	w.dst[w.pos] = u8(v & 0xff)
	w.dst[w.pos + 1] = u8((v >> 8) & 0xff)
	w.dst[w.pos + 2] = u8((v >> 16) & 0xff)
	w.dst[w.pos + 3] = u8((v >> 24) & 0xff)
	w.pos += 4
}

// write_u32_be writes a 32-bit big-endian unsigned integer.
pub fn (mut w Writer) write_u32_be(v u32) ! {
	if w.dst.len - w.pos < 4 {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for u32_be')
	}
	w.dst[w.pos] = u8((v >> 24) & 0xff)
	w.dst[w.pos + 1] = u8((v >> 16) & 0xff)
	w.dst[w.pos + 2] = u8((v >> 8) & 0xff)
	w.dst[w.pos + 3] = u8(v & 0xff)
	w.pos += 4
}

// write_u64_le writes a 64-bit little-endian unsigned integer.
pub fn (mut w Writer) write_u64_le(v u64) ! {
	if w.dst.len - w.pos < 8 {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for u64_le')
	}
	w.dst[w.pos] = u8(v & 0xff)
	w.dst[w.pos + 1] = u8((v >> 8) & 0xff)
	w.dst[w.pos + 2] = u8((v >> 16) & 0xff)
	w.dst[w.pos + 3] = u8((v >> 24) & 0xff)
	w.dst[w.pos + 4] = u8((v >> 32) & 0xff)
	w.dst[w.pos + 5] = u8((v >> 40) & 0xff)
	w.dst[w.pos + 6] = u8((v >> 48) & 0xff)
	w.dst[w.pos + 7] = u8((v >> 56) & 0xff)
	w.pos += 8
}

// write_u64_be writes a 64-bit big-endian unsigned integer.
pub fn (mut w Writer) write_u64_be(v u64) ! {
	if w.dst.len - w.pos < 8 {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for u64_be')
	}
	w.dst[w.pos] = u8((v >> 56) & 0xff)
	w.dst[w.pos + 1] = u8((v >> 48) & 0xff)
	w.dst[w.pos + 2] = u8((v >> 40) & 0xff)
	w.dst[w.pos + 3] = u8((v >> 32) & 0xff)
	w.dst[w.pos + 4] = u8((v >> 24) & 0xff)
	w.dst[w.pos + 5] = u8((v >> 16) & 0xff)
	w.dst[w.pos + 6] = u8((v >> 8) & 0xff)
	w.dst[w.pos + 7] = u8(v & 0xff)
	w.pos += 8
}

// write_u16 writes a 16-bit unsigned integer using the Writer's configured Endianness.
pub fn (mut w Writer) write_u16(v u16) ! {
	match w.endian {
		.little { w.write_u16_le(v)! }
		.big { w.write_u16_be(v)! }
		.unset {
			return errors.new_literal(err_invalid_policy, .invalid_input, 'endianness policy must not be unset')
		}
	}
}

// write_u32 writes a 32-bit unsigned integer using the Writer's configured Endianness.
pub fn (mut w Writer) write_u32(v u32) ! {
	match w.endian {
		.little { w.write_u32_le(v)! }
		.big { w.write_u32_be(v)! }
		.unset {
			return errors.new_literal(err_invalid_policy, .invalid_input, 'endianness policy must not be unset')
		}
	}
}

// write_u64 writes a 64-bit unsigned integer using the Writer's configured Endianness.
pub fn (mut w Writer) write_u64(v u64) ! {
	match w.endian {
		.little { w.write_u64_le(v)! }
		.big { w.write_u64_be(v)! }
		.unset {
			return errors.new_literal(err_invalid_policy, .invalid_input, 'endianness policy must not be unset')
		}
	}
}

// write_i16 writes a 16-bit signed integer using the Writer's configured Endianness.
pub fn (mut w Writer) write_i16(v i16) ! {
	w.write_u16(u16(v))!
}

// write_i32 writes a 32-bit signed integer using the Writer's configured Endianness.
pub fn (mut w Writer) write_i32(v i32) ! {
	w.write_u32(u32(v))!
}

// write_i64 writes a 64-bit signed integer using the Writer's configured Endianness.
pub fn (mut w Writer) write_i64(v i64) ! {
	w.write_u64(u64(v))!
}

// write_f32 writes an IEEE 754 binary32 float using the Writer's configured Endianness.
pub fn (mut w Writer) write_f32(v f32) ! {
	w.write_u32(math.f32_bits(v))!
}

// write_f64 writes an IEEE 754 binary64 float using the Writer's configured Endianness.
pub fn (mut w Writer) write_f64(v f64) ! {
	w.write_u64(math.f64_bits(v))!
}

// write_uvarint writes a canonical unsigned LEB128 integer.
pub fn (mut w Writer) write_uvarint(v u64) ! {
	mut sub := unsafe { w.dst[w.pos..] }
	n := encode_uvarint_into(v, mut sub)!
	w.pos += n
}

// write_svarint writes a ZigZag-encoded canonical signed LEB128 integer.
pub fn (mut w Writer) write_svarint(v i64) ! {
	mut sub := unsafe { w.dst[w.pos..] }
	n := encode_svarint_into(v, mut sub)!
	w.pos += n
}

// write_bytes writes src into dst, rejecting limit breaches, insufficient space, and overlapping ranges atomically.
pub fn (mut w Writer) write_bytes(src []u8) ! {
	if u64(src.len) > w.limits.max_frame_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'write_bytes length exceeds max_frame_bytes')
	}
	if src.len > w.dst.len - w.pos {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for bytes')
	}
	if src.len == 0 {
		return
	}
	if ranges_overlap_bytes(src, w.dst[w.pos..w.pos + src.len]) {
		return errors.new_literal(err_invalid_policy, .conflict, 'source and destination buffers overlap')
	}
	unsafe {
		vmemcpy(&w.dst[w.pos], src.data, src.len)
	}
	w.pos += src.len
}

// write_length_prefixed writes a uvarint length followed by src bytes atomically.
pub fn (mut w Writer) write_length_prefixed(src []u8) ! {
	if u64(src.len) > w.limits.max_frame_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'length-prefixed payload exceeds max_frame_bytes')
	}
	prefix_len := uvarint_len(u64(src.len))
	remaining := w.dst.len - w.pos
	if prefix_len > remaining || src.len > remaining - prefix_len {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for length-prefixed bytes')
	}
	if src.len > 0 && ranges_overlap_bytes(src, w.dst[w.pos..w.pos + prefix_len + src.len]) {
		return errors.new_literal(err_invalid_policy, .conflict, 'source and destination buffers overlap')
	}
	mut sub := unsafe { w.dst[w.pos..] }
	n := encode_uvarint_into(u64(src.len), mut sub)!
	if src.len > 0 {
		unsafe {
			vmemcpy(&w.dst[w.pos + n], src.data, src.len)
		}
	}
	w.pos += n + src.len
}

// write_utf8 validates s against max_string_bytes and UTF-8 before writing its raw bytes atomically.
pub fn (mut w Writer) write_utf8(s string) ! {
	if u64(s.len) > w.limits.max_string_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'utf8 string exceeds max_string_bytes')
	}
	if s == '' {
		return
	}
	s_bytes := unsafe { s.str.vbytes(s.len) }
	bytes.validate_utf8(s_bytes) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid UTF-8 string')
	}
	if s.len > w.dst.len - w.pos {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for utf8 string')
	}
	if ranges_overlap_bytes(s_bytes, w.dst[w.pos..w.pos + s.len]) {
		return errors.new_literal(err_invalid_policy, .conflict, 'source string and destination buffer overlap')
	}
	unsafe {
		vmemcpy(&w.dst[w.pos], s_bytes.data, s.len)
	}
	w.pos += s.len
}

// OwnedWriter is a single-owner heap-backed bounded Writer.
// Call destroy() idempotently when done under -gc none.
pub struct OwnedWriter {
mut:
	buf    []u8
	writer Writer
	valid  bool
}

// new_writer allocates a bounded OwnedWriter with capacity bytes.
pub fn new_writer(capacity int, endian Endianness, limits Limits) !OwnedWriter {
	validate_endianness(endian)!
	limits.validate()!
	if capacity < 0 {
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'negative writer capacity')
	}
	if u64(capacity) > limits.max_frame_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'writer capacity exceeds max_frame_bytes')
	}
	mut buf := []u8{len: capacity}
	w := Writer{
		endian: endian
		limits: limits
		dst:    buf
	}
	return OwnedWriter{
		buf:    buf
		writer: w
		valid:  true
	}
}

// destroy zeroes and frees the underlying buffer; strictly idempotent.
pub fn (mut ow OwnedWriter) destroy() {
	if !ow.valid {
		return
	}
	ow.valid = false
	memory.zeroize_bytes(mut ow.buf)
	unsafe { ow.buf.free() }
	ow.buf = []u8{}
	ow.writer = Writer{}
}

// written_len returns the number of bytes written so far (0 if destroyed).
pub fn (ow &OwnedWriter) written_len() int {
	if !ow.valid {
		return 0
	}
	return ow.writer.written_len()
}

// remaining returns the number of bytes remaining (0 if destroyed).
pub fn (ow &OwnedWriter) remaining() int {
	if !ow.valid {
		return 0
	}
	return ow.writer.remaining()
}

// bytes_view returns a non-owning slice of the bytes written so far (empty if destroyed).
pub fn (ow &OwnedWriter) bytes_view() []u8 {
	if !ow.valid {
		return []u8{}
	}
	return ow.writer.bytes_view()
}

fn (ow &OwnedWriter) check_valid() ! {
	if !ow.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'owned writer has been destroyed')
	}
}

// write_u8 writes a single unsigned byte.
pub fn (mut ow OwnedWriter) write_u8(v u8) ! {
	ow.check_valid()!
	ow.writer.write_u8(v)!
}

// write_u16_le writes a 16-bit little-endian unsigned integer.
pub fn (mut ow OwnedWriter) write_u16_le(v u16) ! {
	ow.check_valid()!
	ow.writer.write_u16_le(v)!
}

// write_u16_be writes a 16-bit big-endian unsigned integer.
pub fn (mut ow OwnedWriter) write_u16_be(v u16) ! {
	ow.check_valid()!
	ow.writer.write_u16_be(v)!
}

// write_u32_le writes a 32-bit little-endian unsigned integer.
pub fn (mut ow OwnedWriter) write_u32_le(v u32) ! {
	ow.check_valid()!
	ow.writer.write_u32_le(v)!
}

// write_u32_be writes a 32-bit big-endian unsigned integer.
pub fn (mut ow OwnedWriter) write_u32_be(v u32) ! {
	ow.check_valid()!
	ow.writer.write_u32_be(v)!
}

// write_u64_le writes a 64-bit little-endian unsigned integer.
pub fn (mut ow OwnedWriter) write_u64_le(v u64) ! {
	ow.check_valid()!
	ow.writer.write_u64_le(v)!
}

// write_u64_be writes a 64-bit big-endian unsigned integer.
pub fn (mut ow OwnedWriter) write_u64_be(v u64) ! {
	ow.check_valid()!
	ow.writer.write_u64_be(v)!
}

// write_u16 writes a 16-bit unsigned integer using the OwnedWriter's Endianness.
pub fn (mut ow OwnedWriter) write_u16(v u16) ! {
	ow.check_valid()!
	ow.writer.write_u16(v)!
}

// write_u32 writes a 32-bit unsigned integer using the OwnedWriter's Endianness.
pub fn (mut ow OwnedWriter) write_u32(v u32) ! {
	ow.check_valid()!
	ow.writer.write_u32(v)!
}

// write_u64 writes a 64-bit unsigned integer using the OwnedWriter's Endianness.
pub fn (mut ow OwnedWriter) write_u64(v u64) ! {
	ow.check_valid()!
	ow.writer.write_u64(v)!
}

// write_i16 writes a 16-bit signed integer using the OwnedWriter's Endianness.
pub fn (mut ow OwnedWriter) write_i16(v i16) ! {
	ow.check_valid()!
	ow.writer.write_i16(v)!
}

// write_i32 writes a 32-bit signed integer using the OwnedWriter's Endianness.
pub fn (mut ow OwnedWriter) write_i32(v i32) ! {
	ow.check_valid()!
	ow.writer.write_i32(v)!
}

// write_i64 writes a 64-bit signed integer using the OwnedWriter's Endianness.
pub fn (mut ow OwnedWriter) write_i64(v i64) ! {
	ow.check_valid()!
	ow.writer.write_i64(v)!
}

// write_f32 writes an IEEE 754 binary32 float using the OwnedWriter's Endianness.
pub fn (mut ow OwnedWriter) write_f32(v f32) ! {
	ow.check_valid()!
	ow.writer.write_f32(v)!
}

// write_f64 writes an IEEE 754 binary64 float using the OwnedWriter's Endianness.
pub fn (mut ow OwnedWriter) write_f64(v f64) ! {
	ow.check_valid()!
	ow.writer.write_f64(v)!
}

// write_uvarint writes a canonical unsigned LEB128 integer.
pub fn (mut ow OwnedWriter) write_uvarint(v u64) ! {
	ow.check_valid()!
	ow.writer.write_uvarint(v)!
}

// write_svarint writes a ZigZag-encoded canonical signed LEB128 integer.
pub fn (mut ow OwnedWriter) write_svarint(v i64) ! {
	ow.check_valid()!
	ow.writer.write_svarint(v)!
}

// write_bytes writes src into the OwnedWriter buffer atomically.
pub fn (mut ow OwnedWriter) write_bytes(src []u8) ! {
	ow.check_valid()!
	ow.writer.write_bytes(src)!
}

// write_length_prefixed writes a uvarint length followed by src bytes atomically.
pub fn (mut ow OwnedWriter) write_length_prefixed(src []u8) ! {
	ow.check_valid()!
	ow.writer.write_length_prefixed(src)!
}

// write_utf8 validates s and writes its UTF-8 bytes atomically.
pub fn (mut ow OwnedWriter) write_utf8(s string) ! {
	ow.check_valid()!
	ow.writer.write_utf8(s)!
}
