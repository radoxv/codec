module codec

import base.errors
import io

fn default_limits() Limits {
	return Limits{
		max_frame_bytes:   4096
		max_nesting_depth: 16
		max_elements:      256
		max_string_bytes:  1024
	}
}

struct MemReader {
	data       []u8
	chunk_size int
mut:
	pos int
}

fn (mut r MemReader) read(mut buf []u8) !int {
	if r.pos >= r.data.len {
		return IError(io.Eof{})
	}
	avail := r.data.len - r.pos
	mut n := if buf.len < avail { buf.len } else { avail }
	if r.chunk_size > 0 && n > r.chunk_size {
		n = r.chunk_size
	}
	for i in 0 .. n {
		buf[i] = r.data[r.pos + i]
	}
	r.pos += n
	return n
}

struct ShortWriter {
	chunk_size int
	fail_zero  bool
mut:
	buf []u8
}

fn (mut w ShortWriter) write(data []u8) !int {
	if w.fail_zero {
		return 0
	}
	if data.len == 0 {
		return 0
	}
	n := if w.chunk_size > 0 && data.len > w.chunk_size { w.chunk_size } else { data.len }
	for i in 0 .. n {
		w.buf << data[i]
	}
	return n
}

fn (mut w ShortWriter) free_buf() {
	unsafe { w.buf.free() }
}

fn check_owned_writer_values(data []u8, lim Limits) ! {
	mut r := new_reader(data, .little, lim)!
	u8v := r.read_u8()!
	assert u8v == 0x42
	u32v := r.read_u32()!
	assert u32v == 0x12345678
	i64v := r.read_i64()!
	assert i64v == -9876543210123
	f64v := r.read_f64()!
	assert f64v == 3.25
	assert r.is_eof()
}

fn check_owned_writer_roundtrip(lim Limits) ! {
	mut ow := new_writer(64, .little, lim)!
	defer {
		ow.destroy()
	}
	ow.write_u8(0x42)!
	ow.write_u32(0x12345678)!
	ow.write_i64(-9876543210123)!
	ow.write_f64(3.25)!
	assert ow.written_len() == 1 + 4 + 8 + 8
	assert ow.remaining() == 64 - 21
	check_owned_writer_values(ow.bytes_view(), lim)!
}

fn test_constants_and_policies() {
	assert version == '0.1.0'
	assert frame_header_bytes == 12
	assert frame_checksum_bytes == 4
	assert max_varint_bytes == 10
	assert frame_magic == [u8(`C`), `D`, `C`, `F`]!

	Limits{}.validate() or {
		assert err.code() == err_invalid_limits
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	bad_lim := Limits{
		max_frame_bytes:   100
		max_nesting_depth: 0
		max_elements:      10
		max_string_bytes:  10
	}
	bad_lim.validate() or {
		assert err.code() == err_invalid_limits
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	lim := default_limits()
	lim.validate() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
	}

	mut buf := []u8{len: 16}
	defer {
		unsafe { buf.free() }
	}
	if _ := new_reader(buf, .unset, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	if _ := new_writer_into(mut buf, .unset, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	if _ := new_writer(16, .unset, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	if _ := encode_frame_into(mut buf, [], .unset, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	if _, _ := decode_frame(buf, .unset, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn check_reader_endian_values(data []u8, lim Limits) ! {
	mut rl := new_reader(data, .little, lim)!
	u32v := rl.read_u32()!
	assert u32v == 0x12345678
	u16v := rl.read_u16_be()!
	assert u16v == 0xabcd
	i16v := rl.read_i16()!
	assert i16v == -1234
	i32v := rl.read_i32()!
	assert i32v == -123456
	f32v := rl.read_f32()!
	assert f32v == 1.5
	assert rl.is_eof()

	// Seek & skip atomicity
	rl.seek(12)!
	assert rl.position() == 12
	rl.seek(-1) or {
		assert err.code() == err_out_of_bounds
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert rl.position() == 12
	rl.seek(100) or {
		assert err.code() == err_out_of_bounds
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert rl.position() == 12
	rl.skip(100) or {
		assert err.code() == err_out_of_bounds
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert rl.position() == 12
	rl.skip(-1) or {
		assert err.code() == err_out_of_bounds
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert rl.position() == 12

	// Error atomicity on truncated read
	pos_before := rl.position()
	if _ := rl.read_u64() {
		assert false
	} else {
		assert err.code() == err_unexpected_eof
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert rl.position() == pos_before
}

fn test_reader_writer_endian_and_atomicity() {
	lim := default_limits()
	mut buf := []u8{len: 64}
	defer {
		unsafe { buf.free() }
	}
	// Little-endian
	mut wl := new_writer_into(mut buf, .little, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	wl.write_u32(0x12345678) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert buf[0] == 0x78 && buf[1] == 0x56 && buf[2] == 0x34 && buf[3] == 0x12
	wl.write_u16_be(0xabcd) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert buf[4] == 0xab && buf[5] == 0xcd
	wl.write_i16(-1234) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	wl.write_i32(-123456) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	wl.write_f32(1.5) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}

	check_reader_endian_values(wl.bytes_view(), lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
	}

	// OwnedWriter roundtrip and idempotent destroy
	check_owned_writer_roundtrip(lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
	}
	check_owned_writer_destroy(lim)
}

fn check_owned_writer_destroy(lim Limits) {
	mut ow := new_writer(8, .big, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	ow.write_u32(0x11223344) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		ow.destroy()
		assert false
		return
	}
	expected := [u8(0x11), 0x22, 0x33, 0x44]
	defer {
		unsafe { expected.free() }
	}
	assert ow.bytes_view() == expected
	ow.destroy()
	ow.destroy()
	assert ow.written_len() == 0
	ow.write_u8(1) or {
		assert err.code() == err_uninitialized
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn test_writer_sentinel_atomicity_and_overlap() {
	lim := Limits{
		max_frame_bytes:   16
		max_nesting_depth: 4
		max_elements:      16
		max_string_bytes:  8
	}
	mut dst := []u8{len: 6, init: u8(0xa5)}
	defer {
		unsafe { dst.free() }
	}
	mut w := new_writer_into(mut dst, .little, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	w.write_u16(0x0102) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	// Try to write u64 (8 bytes) when only 4 remain -> must fail and leave dst[2..6] as 0xa5
	w.write_u64(0x1122334455667788) or {
		assert err.code() == err_buffer_too_small
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert w.written_len() == 2
	for i in 2 .. 6 {
		assert dst[i] == 0xa5
	}
	// write_length_prefixed that doesn't fit -> prefix must NOT be written
	payload := [u8(1), 2, 3, 4]
	defer {
		unsafe { payload.free() }
	}
	w.write_length_prefixed(payload) or {
		assert err.code() == err_buffer_too_small
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert w.written_len() == 2
	for i in 2 .. 6 {
		assert dst[i] == 0xa5
	}
	// write_utf8 invalid UTF-8 -> must fail and leave dst[2..6] as 0xa5
	bad_bytes := [u8(0xff), 0xfe]
	defer {
		unsafe { bad_bytes.free() }
	}
	bad_utf8 := unsafe { tos(bad_bytes.data, bad_bytes.len) }
	w.write_utf8(bad_utf8) or {
		assert err.code() == err_invalid_utf8
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert w.written_len() == 2
	for i in 2 .. 6 {
		assert dst[i] == 0xa5
	}
	// write_bytes overlap rejection
	overlap_slice := unsafe { dst[1..4] }
	w.write_bytes(overlap_slice) or {
		assert err.code() == err_invalid_policy
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert w.written_len() == 2
	for i in 2 .. 6 {
		assert dst[i] == 0xa5
	}
}

fn test_utf8_views_and_embedded_nul() {
	lim := default_limits()
	raw := [u8(`a`), 0x00, `b`, 0xc3, 0xa9]
	defer {
		unsafe { raw.free() }
	}
	mut r := new_reader(raw, .little, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	s := r.read_utf8_view(5) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert s.len == 5
	assert s[0] == `a` && s[1] == 0 && s[2] == `b`
	assert r.position() == 5

	// Invalid UTF-8 leaves cursor unchanged
	bad := [u8(0x80), 0x80]
	defer {
		unsafe { bad.free() }
	}
	mut r2 := new_reader(bad, .little, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	if _ := r2.read_utf8_view(2) {
		assert false
	} else {
		assert err.code() == err_invalid_utf8
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert r2.position() == 0
}

fn test_varint_and_zigzag_matrix() {
	mut buf := []u8{len: 16, init: u8(0xa5)}
	defer {
		unsafe { buf.free() }
	}
	// max_u64 -> 10 bytes ending in 0x01
	n := encode_uvarint_into(max_u64, mut buf) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert n == 10
	expected_max := [u8(0xff), 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01]
	defer {
		unsafe { expected_max.free() }
	}
	assert buf[..n] == expected_max
	v, consumed := decode_uvarint(buf[..n]) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert v == max_u64 && consumed == 10

	// Byte-10 matrix: 0x00 -> non_canonical (30008), 0x02 / 0x80 -> overflow (30007)
	overlong_10 := [u8(0xff), 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x00]
	defer {
		unsafe { overlong_10.free() }
	}
	if _, _ := decode_uvarint(overlong_10) {
		assert false
	} else {
		assert err.code() == err_non_canonical_varint
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	overflow_10_a := [u8(0xff), 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x02]
	defer {
		unsafe { overflow_10_a.free() }
	}
	if _, _ := decode_uvarint(overflow_10_a) {
		assert false
	} else {
		assert err.code() == err_varint_overflow
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	overflow_10_b := [u8(0x80), 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80]
	defer {
		unsafe { overflow_10_b.free() }
	}
	if _, _ := decode_uvarint(overflow_10_b) {
		assert false
	} else {
		assert err.code() == err_varint_overflow
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	// Overlong 2-byte [0x80, 0x00] -> 30008
	overlong_2 := [u8(0x80), 0x00]
	defer {
		unsafe { overlong_2.free() }
	}
	if _, _ := decode_uvarint(overlong_2) {
		assert false
	} else {
		assert err.code() == err_non_canonical_varint
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	// Truncated -> 30004
	trunc_1 := [u8(0x80)]
	defer {
		unsafe { trunc_1.free() }
	}
	if _, _ := decode_uvarint(trunc_1) {
		assert false
	} else {
		assert err.code() == err_unexpected_eof
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	// ZigZag extrema: min_i64 <-> max_u64
	sn := encode_svarint_into(min_i64, mut buf) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert sn == 10
	assert buf[..sn] == expected_max
	sv, scons := decode_svarint(buf[..sn]) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert sv == min_i64 && scons == 10

	// Atomicity on small buffer
	mut small := []u8{len: 2, init: u8(0xa5)}
	defer {
		unsafe { small.free() }
	}
	if _ := encode_uvarint_into(16384, mut small) {
		assert false
	} else {
		assert err.code() == err_buffer_too_small
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert small[0] == 0xa5 && small[1] == 0xa5
}

fn test_frame_golden_policies_and_tamper() {
	lim := default_limits()
	mut dst := []u8{len: 64}
	defer {
		unsafe { dst.free() }
	}
	// Empty CRC32C golden: 4344434601010000000000004e275e9f
	n_empty := encode_frame_into(mut dst, [], .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert n_empty == 16
	golden := [u8(0x43), 0x44, 0x43, 0x46, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x4e,
		0x27, 0x5e, 0x9f]
	defer {
		unsafe { golden.free() }
	}
	assert dst[..n_empty] == golden

	// Round-trip payload
	payload := 'hello-codec-frame'.bytes()
	defer {
		unsafe { payload.free() }
	}
	n_msg := encode_frame_into(mut dst, payload, .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	fv, consumed := decode_frame(dst[..n_msg], .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert consumed == n_msg
	assert fv.checksum_verified
	assert fv.payload == payload

	// Downgrade rejection: CRC frame under .none_checksum -> 30009
	if _, _ := decode_frame(dst[..n_msg], .none_checksum, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_frame
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	// None frame under .crc32c -> 30009
	mut no_crc_buf := []u8{len: 32}
	defer {
		unsafe { no_crc_buf.free() }
	}
	n_nocrc := encode_frame_into(mut no_crc_buf, payload, .none_checksum, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	if _, _ := decode_frame(no_crc_buf[..n_nocrc], .crc32c, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_frame
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	// Tamper payload byte -> 30010
	dst[13] ^= 0x01
	if _, _ := decode_frame(dst[..n_msg], .crc32c, lim) {
		assert false
	} else {
		assert err.code() == err_corrupt_checksum
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	dst[13] ^= 0x01

	// Oversize header rejected before alloc even if truncated
	mut over := []u8{len: 12}
	defer {
		unsafe { over.free() }
	}
	over[0] = frame_magic[0]
	over[1] = frame_magic[1]
	over[2] = frame_magic[2]
	over[3] = frame_magic[3]
	over[4] = 1
	over[5] = 1
	over[8] = 0x00
	over[9] = 0x00
	over[10] = 0x10
	over[11] = 0x00 // 1048576
	small_lim := Limits{
		max_frame_bytes:   64
		max_nesting_depth: 4
		max_elements:      16
		max_string_bytes:  64
	}
	if _, _ := decode_frame(over, .crc32c, small_lim) {
		assert false
	} else {
		assert err.code() == err_limit_exceeded
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn test_streaming_read_write_frame() {
	lim := default_limits()
	payload := 'stream-payload-123'.bytes()
	defer {
		unsafe { payload.free() }
	}
	mut sw := ShortWriter{
		chunk_size: 1
		buf:        []u8{len: 0, cap: 128}
	}
	defer {
		sw.free_buf()
	}
	written := write_frame_to(mut sw, payload, .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert written == frame_header_bytes + payload.len + frame_checksum_bytes
	assert sw.buf.len == written

	// Read 1 byte at a time
	mut mr := MemReader{
		data:       sw.buf
		chunk_size: 1
	}
	mut frame1, ok1 := read_frame_from(mut mr, .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		frame1.destroy()
	}
	assert ok1
	assert frame1.checksum_verified()
	assert frame1.payload() == payload

	// Clean EOF at frame boundary -> (OwnedFrame{}, false)
	mut frame2, ok2 := read_frame_from(mut mr, .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		frame2.destroy()
	}
	assert !ok2

	// Mid-header EOF -> 30004
	mut mr_hdr := MemReader{
		data:       unsafe { sw.buf[..5] }
		chunk_size: 1
	}
	if _, _ := read_frame_from(mut mr_hdr, .crc32c, lim) {
		assert false
	} else {
		assert err.code() == err_unexpected_eof
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	// Mid-payload EOF -> 30004
	mut mr_pay := MemReader{
		data:       unsafe { sw.buf[..15] }
		chunk_size: 1
	}
	if _, _ := read_frame_from(mut mr_pay, .crc32c, lim) {
		assert false
	} else {
		assert err.code() == err_unexpected_eof
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	// Zero-write sink -> 30004
	mut zw := ShortWriter{
		fail_zero: true
	}
	defer {
		zw.free_buf()
	}
	if _ := write_frame_to(mut zw, payload, .crc32c, lim) {
		assert false
	} else {
		assert err.code() == err_unexpected_eof
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

const err_test_transport = 30999

struct ScriptedReader {
	data          []u8
	partial_limit int
	fail_at_start bool
	fail_after    bool
mut:
	pos int
}

fn (mut r ScriptedReader) read(mut buf []u8) !int {
	if r.fail_at_start && r.pos == 0 {
		return errors.new_literal(err_test_transport, .unavailable, 'transport read error at byte 0')
	}
	if r.fail_after && r.pos >= r.partial_limit {
		return errors.new_literal(err_test_transport, .unavailable, 'transport read error after partial read')
	}
	if r.pos >= r.data.len {
		return IError(io.Eof{})
	}
	avail := r.data.len - r.pos
	mut n := if buf.len < avail { buf.len } else { avail }
	if r.fail_after && r.pos + n > r.partial_limit {
		n = r.partial_limit - r.pos
	}
	for i in 0 .. n {
		buf[i] = r.data[r.pos + i]
	}
	r.pos += n
	return n
}

fn test_scripted_stream_reader_transport_errors() {
	lim := default_limits()
	payload := 'abc'.bytes()
	defer {
		unsafe { payload.free() }
	}
	mut frame_buf := []u8{len: 32}
	defer {
		unsafe { frame_buf.free() }
	}
	n := encode_frame_into(mut frame_buf, payload, .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}

	// (a) Clean io.Eof before byte 0 -> (OwnedFrame{}, false)
	mut sr_eof := ScriptedReader{
		data: []u8{}
	}
	mut f_eof, ok_eof := read_frame_from(mut sr_eof, .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		f_eof.destroy()
	}
	assert !ok_eof

	// (b) Non-EOF transport error BEFORE byte 0 -> returns error (NOT false!)
	mut sr_err0 := ScriptedReader{
		data:          unsafe { frame_buf[..n] }
		fail_at_start: true
	}
	if _, _ := read_frame_from(mut sr_err0, .crc32c, lim) {
		assert false
	} else {
		assert err.code() == err_test_transport
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	// (c) Non-EOF transport error AFTER a short partial read -> returns error
	mut sr_partial := ScriptedReader{
		data:          unsafe { frame_buf[..n] }
		partial_limit: 4
		fail_after:    true
	}
	if _, _ := read_frame_from(mut sr_partial, .crc32c, lim) {
		assert false
	} else {
		assert err.code() == err_test_transport
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn check_lp_view_ok(ok_buf []u8, lim Limits) ! {
	mut r_ok := unsafe { &Reader(vcalloc(int(sizeof(Reader)))) }
	assert r_ok != unsafe { nil }
	defer {
		unsafe { free(r_ok) }
	}
	unsafe {
		*r_ok = new_reader(ok_buf, .little, lim)!
	}
	b_ok := r_ok.read_u8()!
	assert b_ok == 0xaa
	assert r_ok.position() == 1
	v := r_ok.read_length_prefixed_view()!
	expected_xyz := [u8(`x`), `y`, `z`]
	defer {
		unsafe { expected_xyz.free() }
	}
	assert v == expected_xyz
	assert r_ok.position() == 5
}

fn check_lp_view_trunc(trunc_buf []u8, lim Limits) ! {
	mut r_trunc := unsafe { &Reader(vcalloc(int(sizeof(Reader)))) }
	assert r_trunc != unsafe { nil }
	defer {
		unsafe { free(r_trunc) }
	}
	unsafe {
		*r_trunc = new_reader(trunc_buf, .little, lim)!
	}
	b_trunc := r_trunc.read_u8()!
	assert b_trunc == 0xaa
	pos_before_trunc := r_trunc.position()
	if _ := r_trunc.read_length_prefixed_view() {
		assert false
	} else {
		assert err.code() == err_unexpected_eof
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert r_trunc.position() == pos_before_trunc
}

fn check_lp_view_limit(lim_buf []u8, lim Limits) ! {
	mut r_lim := unsafe { &Reader(vcalloc(int(sizeof(Reader)))) }
	assert r_lim != unsafe { nil }
	defer {
		unsafe { free(r_lim) }
	}
	unsafe {
		*r_lim = new_reader(lim_buf, .little, lim)!
	}
	b_lim := r_lim.read_u8()!
	assert b_lim == 0xaa
	pos_before_lim := r_lim.position()
	if _ := r_lim.read_length_prefixed_view() {
		assert false
	} else {
		assert err.code() == err_limit_exceeded
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert r_lim.position() == pos_before_lim
}

fn test_read_length_prefixed_view_cursor_atomicity() {
	lim := Limits{
		max_frame_bytes:   4
		max_nesting_depth: 4
		max_elements:      16
		max_string_bytes:  16
	}
	ok_buf := [u8(0xaa), 0x03, `x`, `y`, `z`]
	defer {
		unsafe { ok_buf.free() }
	}
	check_lp_view_ok(ok_buf, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}

	trunc_buf := [u8(0xaa), 0x04, `x`, `y`]
	defer {
		unsafe { trunc_buf.free() }
	}
	check_lp_view_trunc(trunc_buf, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}

	lim_buf := [u8(0xaa), 0x05, `a`, `b`, `c`, `d`, `e`]
	defer {
		unsafe { lim_buf.free() }
	}
	check_lp_view_limit(lim_buf, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
}

fn test_encode_frame_into_overlap_and_adjacent() {
	lim := default_limits()
	// Backing buffer: [0..24] for dst, [24..28] for adjacent payload
	mut backing := []u8{len: 28, init: u8(0xa5)}
	defer {
		unsafe { backing.free() }
	}
	backing[24] = `t`
	backing[25] = `e`
	backing[26] = `s`
	backing[27] = `t`

	// Overlapping payload inside dst[..20] -> rejected atomically, EVERY sentinel byte unchanged
	mut dst_ov := unsafe { backing[..20] }
	ov_payload := unsafe { backing[10..14] }
	if _ := encode_frame_into(mut dst_ov, ov_payload, .crc32c, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	for i in 0 .. 24 {
		assert backing[i] == 0xa5
	}

	// Adjacent non-overlapping slices: dst = backing[..20], payload = backing[24..28] -> accepted!
	adj_payload := unsafe { backing[24..28] }
	written := encode_frame_into(mut dst_ov, adj_payload, .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert written == frame_header_bytes + 4 + frame_checksum_bytes
	fv, consumed := decode_frame(dst_ov[..written], .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert consumed == written
	assert fv.checksum_verified
	assert fv.payload == adj_payload
}
