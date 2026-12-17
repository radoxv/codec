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
	assert version == '0.3.1'
	assert frame_header_bytes == 12
	assert frame_checksum_bytes == 4
	assert max_varint_bytes == 10
	assert frame_magic == [u8(`C`), `D`, `C`, `F`]!

	Limits{}.validate() or {
		assert err.code() == err_invalid_limits
		errors.destroy_error(err)
	}
	bad_lim := Limits{
		max_frame_bytes:   100
		max_nesting_depth: 0
		max_elements:      10
		max_string_bytes:  10
	}
	bad_lim.validate() or {
		assert err.code() == err_invalid_limits
		errors.destroy_error(err)
	}

	lim := default_limits()
	lim.validate() or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}
	if _ := new_writer_into(mut buf, .unset, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
	}
	if _ := new_writer(16, .unset, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
	}
	if _ := encode_frame_into(mut buf, [], .unset, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
	}
	if _, _ := decode_frame(buf, .unset, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}
	assert rl.position() == 12
	rl.seek(100) or {
		assert err.code() == err_out_of_bounds
		errors.destroy_error(err)
	}
	assert rl.position() == 12
	rl.skip(100) or {
		assert err.code() == err_out_of_bounds
		errors.destroy_error(err)
	}
	assert rl.position() == 12
	rl.skip(-1) or {
		assert err.code() == err_out_of_bounds
		errors.destroy_error(err)
	}
	assert rl.position() == 12

	// Error atomicity on truncated read
	pos_before := rl.position()
	if _ := rl.read_u64() {
		assert false
	} else {
		assert err.code() == err_unexpected_eof
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	wl.write_u32(0x12345678) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert buf[0] == 0x78 && buf[1] == 0x56 && buf[2] == 0x34 && buf[3] == 0x12
	wl.write_u16_be(0xabcd) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert buf[4] == 0xab && buf[5] == 0xcd
	wl.write_i16(-1234) or {
		errors.destroy_error(err)
		assert false
		return
	}
	wl.write_i32(-123456) or {
		errors.destroy_error(err)
		assert false
		return
	}
	wl.write_f32(1.5) or {
		errors.destroy_error(err)
		assert false
		return
	}

	check_reader_endian_values(wl.bytes_view(), lim) or {
		errors.destroy_error(err)
		assert false
	}

	// OwnedWriter roundtrip and idempotent destroy
	check_owned_writer_roundtrip(lim) or {
		errors.destroy_error(err)
		assert false
	}
	check_owned_writer_destroy(lim)
}

fn check_owned_writer_destroy(lim Limits) {
	mut ow := new_writer(8, .big, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	ow.write_u32(0x11223344) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	w.write_u16(0x0102) or {
		errors.destroy_error(err)
		assert false
		return
	}
	// Try to write u64 (8 bytes) when only 4 remain -> must fail and leave dst[2..6] as 0xa5
	w.write_u64(0x1122334455667788) or {
		assert err.code() == err_buffer_too_small
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}
	assert w.written_len() == 2
	for i in 2 .. 6 {
		assert dst[i] == 0xa5
	}
	// write_bytes overlap rejection
	overlap_slice := unsafe { dst[1..4] }
	w.write_bytes(overlap_slice) or {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	s := r.read_utf8_view(5) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := r2.read_utf8_view(2) {
		assert false
	} else {
		assert err.code() == err_invalid_utf8
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}
	overflow_10_a := [u8(0xff), 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x02]
	defer {
		unsafe { overflow_10_a.free() }
	}
	if _, _ := decode_uvarint(overflow_10_a) {
		assert false
	} else {
		assert err.code() == err_varint_overflow
		errors.destroy_error(err)
	}
	overflow_10_b := [u8(0x80), 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80]
	defer {
		unsafe { overflow_10_b.free() }
	}
	if _, _ := decode_uvarint(overflow_10_b) {
		assert false
	} else {
		assert err.code() == err_varint_overflow
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}

	// ZigZag extrema: min_i64 <-> max_u64
	sn := encode_svarint_into(min_i64, mut buf) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert sn == 10
	assert buf[..sn] == expected_max
	sv, scons := decode_svarint(buf[..sn]) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	fv, consumed := decode_frame(dst[..n_msg], .crc32c, lim) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}
	// None frame under .crc32c -> 30009
	mut no_crc_buf := []u8{len: 32}
	defer {
		unsafe { no_crc_buf.free() }
	}
	n_nocrc := encode_frame_into(mut no_crc_buf, payload, .none_checksum, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _, _ := decode_frame(no_crc_buf[..n_nocrc], .crc32c, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_frame
		errors.destroy_error(err)
	}

	// Tamper payload byte -> 30010
	dst[13] ^= 0x01
	if _, _ := decode_frame(dst[..n_msg], .crc32c, lim) {
		assert false
	} else {
		assert err.code() == err_corrupt_checksum
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}

	// (a) Clean io.Eof before byte 0 -> (OwnedFrame{}, false)
	mut sr_eof := ScriptedReader{
		data: []u8{}
	}
	mut f_eof, ok_eof := read_frame_from(mut sr_eof, .crc32c, lim) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}

	trunc_buf := [u8(0xaa), 0x04, `x`, `y`]
	defer {
		unsafe { trunc_buf.free() }
	}
	check_lp_view_trunc(trunc_buf, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}

	lim_buf := [u8(0xaa), 0x05, `a`, `b`, `c`, `d`, `e`]
	defer {
		unsafe { lim_buf.free() }
	}
	check_lp_view_limit(lim_buf, lim) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}
	for i in 0 .. 24 {
		assert backing[i] == 0xa5
	}

	// Adjacent non-overlapping slices: dst = backing[..20], payload = backing[24..28] -> accepted!
	adj_payload := unsafe { backing[24..28] }
	written := encode_frame_into(mut dst_ov, adj_payload, .crc32c, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert written == frame_header_bytes + 4 + frame_checksum_bytes
	fv, consumed := decode_frame(dst_ov[..written], .crc32c, lim) or {
		errors.destroy_error(err)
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

fn check_storage_stpg_compat(golden_stpg_prefix []u8, stpg_payload []u8, mut stpg_buf []u8, lim Limits) ! {
	assert stpg_buf.len == 512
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
	pw.write_u64_le(u64(1))!
	pw.write_u64_le(u64(42))!
	pw.write_u32_le(u32(4))!
	pw.write_u32_le(u32(0))!
	pw.write_bytes(stpg_payload)!
	mut st := bits.crc32c_init()
	st = bits.crc32c_update(st, unsafe { stpg_buf[0..28] })
	st = bits.crc32c_update(st, unsafe { stpg_buf[32..512] })
	stpg_crc := bits.crc32c_finalize(st)
	stpg_buf[28] = u8(stpg_crc & u32(0xff))
	stpg_buf[29] = u8((stpg_crc >> 8) & u32(0xff))
	stpg_buf[30] = u8((stpg_crc >> 16) & u32(0xff))
	stpg_buf[31] = u8((stpg_crc >> 24) & u32(0xff))
	assert unsafe { stpg_buf[..36] } == golden_stpg_prefix
	for i in 36 .. 512 {
		assert stpg_buf[i] == 0
	}

	mut pr := unsafe { &Reader(vcalloc(int(sizeof(Reader)))) }
	assert pr != unsafe { nil }
	defer {
		unsafe { free(pr) }
	}
	unsafe {
		*pr = new_reader(stpg_buf, .little, lim)!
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
	assert pid == u64(1) && plsn == u64(42)
	assert pplen == u32(4) && pcrc == u32(0xc2b7f00e) && ppay == stpg_payload

	// Flipping a trailing padding byte must invalidate the full 512B page CRC
	stpg_buf[500] ^= u8(0x01)
	mut st_bad := bits.crc32c_init()
	st_bad = bits.crc32c_update(st_bad, unsafe { stpg_buf[0..28] })
	st_bad = bits.crc32c_update(st_bad, unsafe { stpg_buf[32..512] })
	assert bits.crc32c_finalize(st_bad) != pcrc
	stpg_buf[500] ^= u8(0x01)
}

fn write_storage_jrhd_into(mut jrnl_buf []u8, lim Limits) !u64 {
	mut hw := new_writer_into(mut jrnl_buf, .little, lim)!
	hw.write_u8(`J`)!
	hw.write_u8(`R`)!
	hw.write_u8(`H`)!
	hw.write_u8(`D`)!
	hw.write_u16_le(u16(1))!
	hw.write_u8(u8(1))!
	hw.write_u8(u8(0))!
	hw.write_u64_le(u64(1))!
	hw.write_u64_le(u64(4))!
	hw.write_u64_le(u64(0))!
	hw.write_u32_le(u32(0))!
	hw.write_u32_le(u32(0))!
	jrhd_crc := bits.crc32c(unsafe { jrnl_buf[0..36] })
	jrnl_buf[36] = u8(jrhd_crc & u32(0xff))
	jrnl_buf[37] = u8((jrhd_crc >> 8) & u32(0xff))
	jrnl_buf[38] = u8((jrhd_crc >> 16) & u32(0xff))
	jrnl_buf[39] = u8((jrhd_crc >> 24) & u32(0xff))
	return u64(jrhd_crc)
}

fn check_storage_jrhd_header(mut jr Reader, expected_crc u32) ! {
	jm0 := jr.read_u8()!
	jm1 := jr.read_u8()!
	jm2 := jr.read_u8()!
	jm3 := jr.read_u8()!
	jver := jr.read_u16_le()!
	jflags := jr.read_u8()!
	jres := jr.read_u8()!
	jid := jr.read_u64_le()!
	jnseq := jr.read_u64_le()!
	jsseq := jr.read_u64_le()!
	jslen := jr.read_u32_le()!
	jhcrc := jr.read_u32_le()!
	assert jm0 == `J` && jm1 == `R` && jm2 == `H` && jm3 == `D`
	assert jver == u16(1) && jflags == u8(1) && jres == u8(0)
	assert jid == u64(1) && jnseq == u64(4) && jsseq == u64(0) && jslen == u32(0)
	assert jhcrc == expected_crc && jr.position() == 40
}

fn check_storage_jrnl_compat(golden_jrnl []u8, p1 []u8, p2 []u8, p3 []u8, mut jrnl_buf []u8, mut corrupt []u8, mut corrupt_hdr []u8, lim Limits) ! {
	// 40-byte JRHD file header (version=1, flags=1 crc32c, jid=1, next_seq=4, snap_seq=0, snap_len=0)
	jrhd_crc := write_storage_jrhd_into(mut jrnl_buf, lim)!

	mut jrnl_tail0 := unsafe { jrnl_buf[40..] }
	n1 := encode_storage_jrnl_record_into(mut jrnl_tail0, 1, 1, 1, 0, p1, lim)!
	assert n1 == 40
	mut jrnl_tail1 := unsafe { jrnl_buf[80..] }
	n2 := encode_storage_jrnl_record_into(mut jrnl_tail1, 1, 1, 2, 40, p2, lim)!
	assert n2 == 39
	mut jrnl_tail2 := unsafe { jrnl_buf[119..] }
	n3 := encode_storage_jrnl_record_into(mut jrnl_tail2, 1, 1, 3, 80, p3, lim)!
	assert n3 == 41
	assert jrnl_buf == golden_jrnl

	// Clean read of JRHD + 3 event records up to r.is_eof() == true
	mut jr := new_reader(golden_jrnl, .little, lim)!
	check_storage_jrhd_header(mut jr, u32(jrhd_crc))!

	rec1 := read_storage_jrnl_record(mut jr)!
	assert rec1.kind == 1 && rec1.flags == 1 && rec1.seq == 1 && rec1.prev_offset == 0
		&& rec1.payload == p1
	rec2 := read_storage_jrnl_record(mut jr)!
	assert rec2.kind == 1 && rec2.flags == 1 && rec2.seq == 2 && rec2.prev_offset == 40
		&& rec2.payload == p2
	rec3 := read_storage_jrnl_record(mut jr)!
	assert rec3.kind == 1 && rec3.flags == 1 && rec3.seq == 3 && rec3.prev_offset == 80
		&& rec3.payload == p3
	assert jr.is_eof()

	// 3. Torn final record (truncated mid-record at 154B) -> err_unexpected_eof (30004), position unchanged
	torn := unsafe { golden_jrnl[..154] }
	mut tr := new_reader(torn, .little, lim)!
	tr.skip(40)!
	_ = read_storage_jrnl_record(mut tr)!
	_ = read_storage_jrnl_record(mut tr)!
	assert tr.position() == 119
	if _ := read_storage_jrnl_record(mut tr) {
		assert false
	} else {
		assert err.code() == err_unexpected_eof
		errors.destroy_error(err)
	}
	assert tr.position() == 119

	// 4. Corrupt interior record (tampered payload in record 2 @ offset 80) -> err_corrupt_checksum (30010)
	corrupt[80 + 32] ^= u8(0x01)
	mut cr := new_reader(corrupt, .little, lim)!
	cr.skip(40)!
	crec1 := read_storage_jrnl_record(mut cr)!
	assert crec1.seq == 1 && crec1.payload == p1
	assert cr.position() == 80
	if _ := read_storage_jrnl_record(mut cr) {
		assert false
	} else {
		assert err.code() == err_corrupt_checksum
		errors.destroy_error(err)
	}
	assert cr.position() == 80

	// Corrupt interior record header (record 2 @ offset 80) -> err_corrupt_checksum (30010), position unchanged
	corrupt_hdr[80 + 8] ^= u8(0x01)
	mut chr := new_reader(corrupt_hdr, .little, lim)!
	chr.skip(40)!
	_ = read_storage_jrnl_record(mut chr)!
	assert chr.position() == 80
	if _ := read_storage_jrnl_record(mut chr) {
		assert false
	} else {
		assert err.code() == err_corrupt_checksum
		errors.destroy_error(err)
	}
	assert chr.position() == 80
}

fn test_storage_v010_binary_compat() {
	lim := default_limits()

	// 1. Frozen radoxv/storage v0.1.0 512B STPG page (32B header + 4B "data" + 476B zero padding; CRC over [0..28]+[32..512])
	golden_stpg_prefix := [
		u8(0x53),
		0x54,
		0x50,
		0x47,
		0x01,
		0x00,
		0x02,
		0x01,
		0x01,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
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
		0x0e,
		0xf0,
		0xb7,
		0xc2,
		0x64,
		0x61,
		0x74,
		0x61,
	]
	defer {
		unsafe { golden_stpg_prefix.free() }
	}
	stpg_payload := [u8(`d`), `a`, `t`, `a`]
	defer {
		unsafe { stpg_payload.free() }
	}
	mut stpg_buf := []u8{len: 512}
	defer {
		unsafe { stpg_buf.free() }
	}
	check_storage_stpg_compat(golden_stpg_prefix, stpg_payload, mut stpg_buf, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}

	// 2. Frozen radoxv/storage v0.1.0 journal file: 40B JRHD + 3 event JRNL records (prev_offset 0, 40, 80; total 160B)
	golden_jrnl := [
		// 40B JRHD header
		u8(0x4a),
		0x52,
		0x48,
		0x44,
		0x01,
		0x00,
		0x01,
		0x00,
		0x01,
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
		0x00,
		0x06,
		0xc0,
		0x48,
		0x1d,
		// Record 1 (40B @ 40): kind=1 (event), flags=1, seq=1, prev_offset=0, payload="ev01"
		0x4a,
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
		// Record 2 (39B @ 80): kind=1 (event), flags=1, seq=2, prev_offset=40, payload="ev2"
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
		0x28,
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
		0xfa,
		0x2c,
		0xee,
		0xd2,
		0x65,
		0x76,
		0x32,
		0x37,
		0x9b,
		0xce,
		0xa1,
		// Record 3 (41B @ 119): kind=1 (event), flags=1, seq=3, prev_offset=80, payload="ev003"
		0x4a,
		0x52,
		0x4e,
		0x4c,
		0x01,
		0x00,
		0x01,
		0x01,
		0x03,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x00,
		0x50,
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
		0x3d,
		0x16,
		0x57,
		0xe0,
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
	mut jrnl_buf := []u8{len: 160}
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

fn encode_u64_vec(vals []u64) []u8 {
	mut out := []u8{cap: vals.len * max_varint_bytes + 1}
	mut scratch := []u8{len: max_varint_bytes}
	defer {
		unsafe { scratch.free() }
	}
	for v in vals {
		n := encode_uvarint_into(v, mut scratch) or {
			errors.destroy_error(err)
			assert false
			return out
		}
		for i := 0; i < n; i++ {
			out << scratch[i]
		}
	}
	return out
}

fn test_varint_batch_u64_and_u32_happy_and_boundaries() {
	// Empty src / empty dst return (0, 0) atomically
	mut dst64_empty := []u64{}
	mut dst64_one := [u64(0xdeadbeef)]
	defer {
		unsafe { dst64_one.free() }
	}
	c0, b0 := decode_u64_batch_into([], mut dst64_one) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert c0 == 0 && b0 == 0 && dst64_one[0] == u64(0xdeadbeef)
	raw_one := [u8(42)]
	defer {
		unsafe { raw_one.free() }
	}
	c1, b1 := decode_u64_batch_into(raw_one, mut dst64_empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert c1 == 0 && b1 == 0

	// Mixed 1..10-byte u64 batch exercising 8x1B, 4x2B, 3..8B, 9B, 10B, cross-word boundaries
	vals64 := [
		u64(0),
		1,
		12,
		34,
		56,
		78,
		90,
		127, // 8x 1-byte SWAR fast path
		128,
		300,
		8192,
		16383, // 4x 2-byte SWAR fast path
		16384,
		2097151, // 3-byte
		2097152,
		268435455, // 4-byte
		268435456,
		u64(max_u32), // 5-byte
		u64(1) << 35, // 6-byte
		u64(1) << 42, // 7-byte
		u64(1) << 49, // 8-byte
		u64(1) << 56, // 9-byte
		(u64(1) << 63) - 1, // 9-byte max
		u64(1) << 63, // 10-byte min
		max_u64, // 10-byte max
		7, // trailing 1-byte
	]
	defer {
		unsafe { vals64.free() }
	}
	enc64 := encode_u64_vec(vals64)
	defer {
		unsafe { enc64.free() }
	}
	mut out64 := []u64{len: vals64.len + 4, init: u64(0x5555555555555555)}
	defer {
		unsafe { out64.free() }
	}
	n64, used64 := decode_u64_batch_into(enc64, mut out64) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert n64 == vals64.len && used64 == enc64.len
	for i := 0; i < vals64.len; i++ {
		assert out64[i] == vals64[i]
	}
	for i := vals64.len; i < out64.len; i++ {
		assert out64[i] == u64(0x5555555555555555)
	}

	// Exact dst.len cap stops cleanly BEFORE trailing corrupt bytes!
	mut enc64_trailing_bad := []u8{cap: enc64.len + 4}
	defer {
		unsafe { enc64_trailing_bad.free() }
	}
	for b in enc64 {
		enc64_trailing_bad << b
	}
	enc64_trailing_bad << u8(0x80)
	enc64_trailing_bad << u8(0x00) // non-canonical AFTER vals64.len valid varints
	mut exact_dst64 := []u64{len: vals64.len}
	defer {
		unsafe { exact_dst64.free() }
	}
	ne64, ue64 := decode_u64_batch_into(enc64_trailing_bad, mut exact_dst64) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert ne64 == vals64.len && ue64 == enc64.len

	// Mixed 1..5-byte u32 batch exercising 8x1B, 4x2B, 3B, 4B, 5B (including max_u32)
	vals32_u64 := [
		u64(0),
		1,
		2,
		3,
		4,
		5,
		6,
		127,
		128,
		255,
		4096,
		16383,
		16384,
		2097151,
		2097152,
		268435455,
		268435456,
		u64(0x80000000),
		u64(max_u32),
		u64(max_u32 - 1),
		u64(max_u32),
		42,
	]
	defer {
		unsafe { vals32_u64.free() }
	}
	enc32 := encode_u64_vec(vals32_u64)
	defer {
		unsafe { enc32.free() }
	}
	mut out32 := []u32{len: vals32_u64.len + 3, init: u32(0xaaaaaaaa)}
	defer {
		unsafe { out32.free() }
	}
	n32, used32 := decode_u32_batch_into(enc32, mut out32) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert n32 == vals32_u64.len && used32 == enc32.len
	for i := 0; i < vals32_u64.len; i++ {
		assert u64(out32[i]) == vals32_u64[i]
	}
	for i := vals32_u64.len; i < out32.len; i++ {
		assert out32[i] == u32(0xaaaaaaaa)
	}
}

fn check_batch_u64_err_atomic(src []u8, expected_code int) {
	sentinel := u64(0xfeedfacecafebeef)
	mut dst := []u64{len: 32, init: sentinel}
	defer {
		unsafe { dst.free() }
	}
	if _, _ := decode_u64_batch_into(src, mut dst) {
		assert false
	} else {
		assert err.code() == expected_code
		errors.destroy_error(err)
	}
	for v in dst {
		assert v == sentinel
	}
}

fn check_batch_u32_err_atomic(src []u8, expected_code int) {
	sentinel := u32(0xdeadc0de)
	mut dst := []u32{len: 32, init: sentinel}
	defer {
		unsafe { dst.free() }
	}
	if _, _ := decode_u32_batch_into(src, mut dst) {
		assert false
	} else {
		assert err.code() == expected_code
		errors.destroy_error(err)
	}
	for v in dst {
		assert v == sentinel
	}
}

fn test_varint_batch_errors_overlap_and_atomicity() {
	// Prefix of 10 valid varints (past 8-byte SWAR boundary) before corrupt tail
	mut prefix := [u8(1), 2, 3, 4, 5, 6, 7, 8, 9, 10]
	defer {
		unsafe { prefix.free() }
	}

	// 1. Non-canonical [0x80, 0x00] after valid prefix
	mut nc2 := []u8{cap: 16}
	defer {
		unsafe { nc2.free() }
	}
	for b in prefix {
		nc2 << b
	}
	nc2 << u8(0x80)
	nc2 << u8(0x00)
	check_batch_u64_err_atomic(nc2, err_non_canonical_varint)
	check_batch_u32_err_atomic(nc2, err_non_canonical_varint)

	// 2. u64 byte-10 overlong (0x00) and overflow (0x02, 0x80)
	mut b10_nc := []u8{cap: 24}
	mut b10_ov1 := []u8{cap: 24}
	mut b10_ov2 := []u8{cap: 24}
	defer {
		unsafe {
			b10_nc.free()
			b10_ov1.free()
			b10_ov2.free()
		}
	}
	for b in prefix {
		b10_nc << b
		b10_ov1 << b
		b10_ov2 << b
	}
	for _ in 0 .. 9 {
		b10_nc << u8(0xff)
		b10_ov1 << u8(0xff)
		b10_ov2 << u8(0x80)
	}
	b10_nc << u8(0x00)
	b10_ov1 << u8(0x02)
	b10_ov2 << u8(0x80)
	check_batch_u64_err_atomic(b10_nc, err_non_canonical_varint)
	check_batch_u64_err_atomic(b10_ov1, err_varint_overflow)
	check_batch_u64_err_atomic(b10_ov2, err_varint_overflow)

	// 3. u32 byte-5 overlong (0x00) and overflow (0x10, 0x80)
	mut b5_nc := []u8{cap: 20}
	mut b5_ov1 := []u8{cap: 20}
	mut b5_ov2 := []u8{cap: 20}
	defer {
		unsafe {
			b5_nc.free()
			b5_ov1.free()
			b5_ov2.free()
		}
	}
	for b in prefix {
		b5_nc << b
		b5_ov1 << b
		b5_ov2 << b
	}
	for _ in 0 .. 4 {
		b5_nc << u8(0x80)
		b5_ov1 << u8(0xff)
		b5_ov2 << u8(0x80)
	}
	b5_nc << u8(0x00)
	b5_ov1 << u8(0x10)
	b5_ov2 << u8(0x80)
	check_batch_u32_err_atomic(b5_nc, err_non_canonical_varint)
	check_batch_u32_err_atomic(b5_ov1, err_varint_overflow)
	check_batch_u32_err_atomic(b5_ov2, err_varint_overflow)

	// 4. Truncation mid-varint after valid prefix
	mut trunc := []u8{cap: 16}
	defer {
		unsafe { trunc.free() }
	}
	for b in prefix {
		trunc << b
	}
	trunc << u8(0x81)
	trunc << u8(0x82)
	check_batch_u64_err_atomic(trunc, err_unexpected_eof)
	check_batch_u32_err_atomic(trunc, err_unexpected_eof)

	// 5. Overlap between src and dst rejected atomically with err_invalid_policy
	mut aliased64 := []u64{len: 4, init: u64(0x0102030405060708)}
	defer {
		unsafe { aliased64.free() }
	}
	src_alias64 := unsafe { (&u8(aliased64.data)).vbytes(8) }
	if _, _ := decode_u64_batch_into(src_alias64, mut aliased64) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
	}
	for v in aliased64 {
		assert v == u64(0x0102030405060708)
	}

	mut aliased32 := []u32{len: 4, init: u32(0x01020304)}
	defer {
		unsafe { aliased32.free() }
	}
	src_alias32 := unsafe { (&u8(aliased32.data)).vbytes(8) }
	if _, _ := decode_u32_batch_into(src_alias32, mut aliased32) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
	}
	for v in aliased32 {
		assert v == u32(0x01020304)
	}
}

fn test_varint_batch_swar_window_alignments_and_cross_word_boundaries() {
	// Exercise SWAR validator directly inside complete 8-byte windows (count + 8 <= max_count, n - pos >= 8)
	// at every starting alignment 0..7, cross-word continuation, lane-0 non-canonical, and byte-5/byte-10 overflow.
	mut nc := []u8{len: 40}
	mut ov64 := []u8{len: 40}
	mut nc64 := []u8{len: 40}
	mut ov32a := []u8{len: 40}
	mut ov32b := []u8{len: 40}
	mut nc32 := []u8{len: 40}
	defer {
		unsafe {
			nc.free()
			ov64.free()
			nc64.free()
			ov32a.free()
			ov32b.free()
			nc32.free()
		}
	}
	for align := 0; align < 8; align++ {
		// (a) Non-canonical [0x80, 0x00] crossing/inside complete 8-byte SWAR window with trailing valid bytes
		mut p := 0
		for i := 0; i < align; i++ {
			nc[p] = u8(i + 1)
			p++
		}
		nc[p] = u8(0x80)
		nc[p + 1] = u8(0x00)
		p += 2
		for _ in 0 .. 16 {
			nc[p] = u8(1)
			p++
		}
		check_batch_u64_err_atomic(unsafe { nc[..p] }, err_non_canonical_varint)
		check_batch_u32_err_atomic(unsafe { nc[..p] }, err_non_canonical_varint)

		// (b) u64 byte-10 overflow (0x02) and byte-10 non-canonical (0x00) spanning 2 SWAR words + trailing valid bytes
		mut p64 := 0
		for i := 0; i < align; i++ {
			ov64[p64] = u8(i + 1)
			nc64[p64] = u8(i + 1)
			p64++
		}
		for _ in 0 .. 9 {
			ov64[p64] = u8(0xff)
			nc64[p64] = u8(0xff)
			p64++
		}
		ov64[p64] = u8(0x02)
		nc64[p64] = u8(0x00)
		p64++
		for _ in 0 .. 16 {
			ov64[p64] = u8(1)
			nc64[p64] = u8(1)
			p64++
		}
		check_batch_u64_err_atomic(unsafe { ov64[..p64] }, err_varint_overflow)
		check_batch_u64_err_atomic(unsafe { nc64[..p64] }, err_non_canonical_varint)

		// (c) u32 byte-5 overflow (0x10 and 0x80) and byte-5 non-canonical (0x00) at every alignment 0..7 + trailing bytes
		mut p32 := 0
		for i := 0; i < align; i++ {
			ov32a[p32] = u8(i + 1)
			ov32b[p32] = u8(i + 1)
			nc32[p32] = u8(i + 1)
			p32++
		}
		for _ in 0 .. 4 {
			ov32a[p32] = u8(0xff)
			ov32b[p32] = u8(0x80)
			nc32[p32] = u8(0x80)
			p32++
		}
		ov32a[p32] = u8(0x10)
		ov32b[p32] = u8(0x80)
		nc32[p32] = u8(0x00)
		p32++
		for _ in 0 .. 16 {
			ov32a[p32] = u8(1)
			ov32b[p32] = u8(1)
			nc32[p32] = u8(1)
			p32++
		}
		check_batch_u32_err_atomic(unsafe { ov32a[..p32] }, err_varint_overflow)
		check_batch_u32_err_atomic(unsafe { ov32b[..p32] }, err_varint_overflow)
		check_batch_u32_err_atomic(unsafe { nc32[..p32] }, err_non_canonical_varint)
	}

	// Exact-cap trailing corruption: 8 valid 1-byte varints followed immediately by non-canonical [0x80, 0x00]
	// must succeed cleanly for dst.len == 8 on BOTH u64 and u32 without inspecting trailing bytes.
	exact_src := [u8(1), 2, 3, 4, 5, 6, 7, 8, 0x80, 0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0x10]
	defer {
		unsafe { exact_src.free() }
	}
	mut exact64 := []u64{len: 8}
	mut exact32 := []u32{len: 8}
	defer {
		unsafe {
			exact64.free()
			exact32.free()
		}
	}
	c64, b64 := decode_u64_batch_into(exact_src, mut exact64) or {
		errors.destroy_error(err)
		assert false
		return
	}
	c32, b32 := decode_u32_batch_into(exact_src, mut exact32) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert c64 == 8 && b64 == 8 && c32 == 8 && b32 == 8
	for i := 0; i < 8; i++ {
		assert exact64[i] == u64(i + 1) && exact32[i] == u32(i + 1)
	}
}
