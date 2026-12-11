module codec

import base.errors
import io
import kernels.bits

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
	assert version == '0.1.1'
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

struct StorageJrnlRecord {
	kind        u8
	flags       u8
	seq         u64
	prev_offset u64
	payload     []u8
}

fn encode_storage_jrnl_record_into(mut dst []u8, kind u8, flags u8, seq u64, prev_offset u64, payload []u8, lim Limits) !int {
	total := 36 + payload.len
	if dst.len < total {
		return errors.new_literal(err_buffer_too_small, .invalid_input, 'destination too small for storage JRNL record')
	}
	mut w := new_writer_into(mut dst, .little, lim)!
	w.write_u8(`J`)!
	w.write_u8(`R`)!
	w.write_u8(`N`)!
	w.write_u8(`L`)!
	w.write_u16_le(u16(1))!
	w.write_u8(kind)!
	w.write_u8(flags)!
	w.write_u64_le(seq)!
	w.write_u64_le(prev_offset)!
	w.write_u32_le(u32(payload.len))!
	w.write_u32_le(u32(0))!
	w.write_bytes(payload)!
	w.write_u32_le(u32(0))!

	hcrc := bits.crc32c(unsafe { dst[0..28] })
	dst[28] = u8(hcrc & u32(0xff))
	dst[29] = u8((hcrc >> 8) & u32(0xff))
	dst[30] = u8((hcrc >> 16) & u32(0xff))
	dst[31] = u8((hcrc >> 24) & u32(0xff))

	pcrc := bits.crc32c(unsafe { dst[0..32 + payload.len] })
	toff := 32 + payload.len
	dst[toff] = u8(pcrc & u32(0xff))
	dst[toff + 1] = u8((pcrc >> 8) & u32(0xff))
	dst[toff + 2] = u8((pcrc >> 16) & u32(0xff))
	dst[toff + 3] = u8((pcrc >> 24) & u32(0xff))
	return total
}

fn read_storage_jrnl_record(mut r Reader) !StorageJrnlRecord {
	saved := r.position()
	m0 := r.read_u8() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	m1 := r.read_u8() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	m2 := r.read_u8() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	m3 := r.read_u8() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	ver := r.read_u16_le() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	kind := r.read_u8() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	flags := r.read_u8() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	seq := r.read_u64_le() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	prev_off := r.read_u64_le() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	plen := r.read_u32_le() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	hcrc := r.read_u32_le() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	if m0 != `J` || m1 != `R` || m2 != `N` || m3 != `L` || ver != u16(1) {
		r.seek(saved) or { errors.destroy_error(err) }
		return errors.new_literal(err_invalid_frame, .corrupt, 'invalid storage JRNL magic or version')
	}
	hdr_slice := unsafe { r.data[saved..saved + 28] }
	if bits.crc32c(hdr_slice) != hcrc {
		r.seek(saved) or { errors.destroy_error(err) }
		return errors.new_literal(err_corrupt_checksum, .corrupt, 'storage JRNL header crc32c mismatch')
	}
	payload := r.read_bytes_view(int(plen)) or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	pcrc := r.read_u32_le() or {
		r.seek(saved) or { errors.destroy_error(err) }
		return err
	}
	body_slice := unsafe { r.data[saved..saved + 32 + int(plen)] }
	if bits.crc32c(body_slice) != pcrc {
		r.seek(saved) or { errors.destroy_error(err) }
		return errors.new_literal(err_corrupt_checksum, .corrupt, 'storage JRNL payload crc32c mismatch')
	}
	return StorageJrnlRecord{
		kind:        kind
		flags:       flags
		seq:         seq
		prev_offset: prev_off
		payload:     payload
	}
}

fn check_storage_stpg_compat(golden_stpg []u8, stpg_payload []u8, mut stpg_buf []u8, lim Limits) ! {
	mut pw := unsafe { &Writer(vcalloc(int(sizeof(Writer)))) }
	assert pw != unsafe { nil }
	defer {
		unsafe { free(pw) }
	}
	unsafe {
		*pw = new_writer_into(mut stpg_buf, .little, lim)!
	}
	pw.write_u8(`S`)!
	pw.write_u8(`T`)!
	pw.write_u8(`P`)!
	pw.write_u8(`G`)!
	pw.write_u16_le(u16(1))!
	pw.write_u8(u8(2))!
	pw.write_u8(u8(1))!
	pw.write_u64_le(u64(0x0102030405060708))!
	pw.write_u64_le(u64(42))!
	pw.write_u32_le(u32(4))!
	pw.write_u32_le(u32(0))!
	pw.write_bytes(stpg_payload)!
	mut st := bits.crc32c_init()
	st = bits.crc32c_update(st, unsafe { stpg_buf[0..28] })
	st = bits.crc32c_update(st, unsafe { stpg_buf[32..36] })
	stpg_crc := bits.crc32c_finalize(st)
	stpg_buf[28] = u8(stpg_crc & u32(0xff))
	stpg_buf[29] = u8((stpg_crc >> 8) & u32(0xff))
	stpg_buf[30] = u8((stpg_crc >> 16) & u32(0xff))
	stpg_buf[31] = u8((stpg_crc >> 24) & u32(0xff))
	assert stpg_buf == golden_stpg

	mut pr := unsafe { &Reader(vcalloc(int(sizeof(Reader)))) }
	assert pr != unsafe { nil }
	defer {
		unsafe { free(pr) }
	}
	unsafe {
		*pr = new_reader(golden_stpg, .little, lim)!
	}
	pm0 := pr.read_u8()!
	pm1 := pr.read_u8()!
	pm2 := pr.read_u8()!
	pm3 := pr.read_u8()!
	pver := pr.read_u16_le()!
	pkind := pr.read_u8()!
	pflags := pr.read_u8()!
	pid := pr.read_u64_le()!
	plsn := pr.read_u64_le()!
	pplen := pr.read_u32_le()!
	pcrc := pr.read_u32_le()!
	ppay := pr.read_bytes_view(int(pplen))!
	assert pm0 == `S` && pm1 == `T` && pm2 == `P` && pm3 == `G`
	assert pver == u16(1) && pkind == u8(2) && pflags == u8(1)
	assert pid == u64(0x0102030405060708) && plsn == u64(42)
	assert pplen == u32(4) && pcrc == stpg_crc && ppay == stpg_payload
	assert pr.is_eof()
}

fn check_storage_jrnl_compat(golden_jrnl []u8, p1 []u8, p2 []u8, p3 []u8, mut jrnl_buf []u8, mut corrupt []u8, mut corrupt_hdr []u8, lim Limits) ! {
	n1 := encode_storage_jrnl_record_into(mut jrnl_buf, 1, 1, 1, 0, p1, lim)!
	assert n1 == 40
	mut jrnl_tail1 := unsafe { jrnl_buf[40..] }
	n2 := encode_storage_jrnl_record_into(mut jrnl_tail1, 1, 1, 2, 0, p2, lim)!
	assert n2 == 39
	mut jrnl_tail2 := unsafe { jrnl_buf[79..] }
	n3 := encode_storage_jrnl_record_into(mut jrnl_tail2, 2, 1, 3, 40, p3, lim)!
	assert n3 == 41
	assert jrnl_buf == golden_jrnl

	// Clean read up to r.is_eof() == true
	mut jr := new_reader(golden_jrnl, .little, lim)!
	rec1 := read_storage_jrnl_record(mut jr)!
	assert rec1.kind == 1 && rec1.flags == 1 && rec1.seq == 1 && rec1.prev_offset == 0
		&& rec1.payload == p1
	rec2 := read_storage_jrnl_record(mut jr)!
	assert rec2.kind == 1 && rec2.flags == 1 && rec2.seq == 2 && rec2.prev_offset == 0
		&& rec2.payload == p2
	rec3 := read_storage_jrnl_record(mut jr)!
	assert rec3.kind == 2 && rec3.flags == 1 && rec3.seq == 3 && rec3.prev_offset == 40
		&& rec3.payload == p3
	assert jr.is_eof()

	// 3. Torn final record (truncated mid-record) -> err_unexpected_eof (30004), position unchanged
	torn := unsafe { golden_jrnl[..114] }
	mut tr := new_reader(torn, .little, lim)!
	_ = read_storage_jrnl_record(mut tr)!
	_ = read_storage_jrnl_record(mut tr)!
	assert tr.position() == 79
	if _ := read_storage_jrnl_record(mut tr) {
		assert false
	} else {
		assert err.code() == err_unexpected_eof
		errors.destroy_error(err)
	}
	assert tr.position() == 79

	// 4. Corrupt interior record (tampered payload) -> err_corrupt_checksum (30010), prior record intact
	corrupt[40 + 32] ^= u8(0x01)
	mut cr := new_reader(corrupt, .little, lim)!
	crec1 := read_storage_jrnl_record(mut cr)!
	assert crec1.seq == 1 && crec1.payload == p1
	assert cr.position() == 40
	if _ := read_storage_jrnl_record(mut cr) {
		assert false
	} else {
		assert err.code() == err_corrupt_checksum
		errors.destroy_error(err)
	}
	assert cr.position() == 40

	// Corrupt interior record header -> err_corrupt_checksum (30010), position unchanged
	corrupt_hdr[40 + 8] ^= u8(0x01)
	mut chr := new_reader(corrupt_hdr, .little, lim)!
	_ = read_storage_jrnl_record(mut chr)!
	assert chr.position() == 40
	if _ := read_storage_jrnl_record(mut chr) {
		assert false
	} else {
		assert err.code() == err_corrupt_checksum
		errors.destroy_error(err)
	}
	assert chr.position() == 40
}

fn test_storage_v010_binary_compat() {
	lim := default_limits()

	// 1. Frozen radoxv/storage v0.1.0 STPG page header (32B) + 4B payload ("data") = 36B
	golden_stpg := [
		u8(0x53),
		0x54,
		0x50,
		0x47,
		0x01,
		0x00,
		0x02,
		0x01,
		0x08,
		0x07,
		0x06,
		0x05,
		0x04,
		0x03,
		0x02,
		0x01,
		0x2a,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x04,
		0x00,
		0x00,
		0x00,
		0x86,
		0xdd,
		0x31,
		0xcf,
		0x64,
		0x61,
		0x74,
		0x61,
	]
	defer {
		unsafe { golden_stpg.free() }
	}
	stpg_payload := [u8(`d`), `a`, `t`, `a`]
	defer {
		unsafe { stpg_payload.free() }
	}
	mut stpg_buf := []u8{len: 36}
	defer {
		unsafe { stpg_buf.free() }
	}
	check_storage_stpg_compat(golden_stpg, stpg_payload, mut stpg_buf, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}

	// 2. Frozen radoxv/storage v0.1.0 JRNL 3-record sequence (40 + 39 + 41 = 120B)
	golden_jrnl := [
		// Record 1 (40B): kind=1, flags=1, seq=1, prev_offset=0, payload="ev01"
		u8(0x4a),
		0x52,
		0x4e,
		0x4c,
		0x01,
		0x00,
		0x01,
		0x01,
		0x01,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x04,
		0x00,
		0x00,
		0x00,
		0xa0,
		0xeb,
		0x1b,
		0x2e,
		0x65,
		0x76,
		0x30,
		0x31,
		0xcc,
		0x4a,
		0x38,
		0x53,
		// Record 2 (39B): kind=1, flags=1, seq=2, prev_offset=0, payload="ev2"
		0x4a,
		0x52,
		0x4e,
		0x4c,
		0x01,
		0x00,
		0x01,
		0x01,
		0x02,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x03,
		0x00,
		0x00,
		0x00,
		0xad,
		0x4b,
		0xdf,
		0x6e,
		0x65,
		0x76,
		0x32,
		0x37,
		0x9b,
		0xce,
		0xa1,
		// Record 3 (41B): kind=2, flags=1, seq=3, prev_offset=40, payload="ev003"
		0x4a,
		0x52,
		0x4e,
		0x4c,
		0x01,
		0x00,
		0x02,
		0x01,
		0x03,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x28,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x05,
		0x00,
		0x00,
		0x00,
		0xe9,
		0xfa,
		0xd6,
		0xc5,
		0x65,
		0x76,
		0x30,
		0x30,
		0x33,
		0x3d,
		0xa0,
		0xf1,
		0xec,
	]
	defer {
		unsafe { golden_jrnl.free() }
	}
	p1 := [u8(`e`), `v`, `0`, `1`]
	defer {
		unsafe { p1.free() }
	}
	p2 := [u8(`e`), `v`, `2`]
	defer {
		unsafe { p2.free() }
	}
	p3 := [u8(`e`), `v`, `0`, `0`, `3`]
	defer {
		unsafe { p3.free() }
	}
	mut jrnl_buf := []u8{len: 120}
	defer {
		unsafe { jrnl_buf.free() }
	}
	mut corrupt := golden_jrnl.clone()
	defer {
		unsafe { corrupt.free() }
	}
	mut corrupt_hdr := golden_jrnl.clone()
	defer {
		unsafe { corrupt_hdr.free() }
	}
	check_storage_jrnl_compat(golden_jrnl, p1, p2, p3, mut jrnl_buf, mut corrupt, mut corrupt_hdr,
		lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
}
