module main

import base.errors
import codec
import drift_v
import x.json2

const hex_chars = '0123456789abcdef'

fn default_core_limits() codec.Limits {
	return codec.Limits{
		max_frame_bytes:   4096
		max_nesting_depth: 16
		max_elements:      64
		max_string_bytes:  1024
	}
}

fn fmt_hex(vals []u8) string {
	mut raw := unsafe { malloc_noscan(vals.len * 2 + 1) }
	for i := 0; i < vals.len; i++ {
		b := vals[i]
		unsafe {
			raw[i * 2] = hex_chars[b >> 4]
			raw[i * 2 + 1] = hex_chars[b & 0x0f]
		}
	}
	unsafe {
		raw[vals.len * 2] = 0
		return tos(raw, vals.len * 2)
	}
}

fn decode_u8_samples(any_val json2.Any) ![]u8 {
	arr := any_val as []json2.Any
	mut out := []u8{cap: arr.len}
	for item in arr {
		match item {
			i64 { out << u8(item) }
			int { out << u8(item) }
			f64 { out << u8(item) }
			else { return error('sample item is not an integer') }
		}
	}
	return out
}

fn run_codec_core_case(mut ctx drift_v.DriftContext, case_id string) ! {
	op := ctx.when_str(case_id, 'operation')!
	lim := default_core_limits()
	mut ok := true
	mut err_code := ''
	mut category := ''
	mut int_out := i64(0)
	mut bool_out := false
	mut text_out := ''
	mut observed_writes := []string{cap: 2}
	mut out_before := 'empty'
	mut out_after := 'empty'
	mut cursor_before := ''
	mut cursor_after := ''
	defer {
		unsafe {
			if ctx.in_mutation && observed_writes.cap > 0 {
				observed_writes.free()
			}
			if out_before != 'empty' {
				out_before.free()
			}
			if out_after != 'empty' {
				out_after.free()
			}
			if cursor_before != '' {
				cursor_before.free()
			}
			if cursor_after != '' {
				cursor_after.free()
			}
		}
	}

	match op {
		'endian_roundtrip' {
			val := u32(ctx.when_int(case_id, 'int_input')!)
			mut out_le := []u8{len: 4}
			mut out_be := []u8{len: 4}
			defer {
				unsafe {
					out_le.free()
					out_be.free()
				}
			}
			hex_le_before := fmt_hex(out_le)
			hex_be_before := fmt_hex(out_be)
			out_before = '${hex_le_before}|${hex_be_before}'
			unsafe {
				hex_le_before.free()
				hex_be_before.free()
			}
			mut w_le := codec.new_writer_into(mut out_le, .little, lim)!
			w_le.write_u32(val)!
			mut w_be := codec.new_writer_into(mut out_be, .big, lim)!
			w_be.write_u32(val)!
			mut r_le := codec.new_reader(w_le.bytes_view(), .little, lim)!
			mut r_be := codec.new_reader(w_be.bytes_view(), .big, lim)!
			cursor_before = '${r_le.position()}|${r_be.position()}'
			got_le := r_le.read_u32()!
			got_be := r_be.read_u32()!
			if got_le != val || got_be != val {
				return error('endian roundtrip mismatch')
			}
			hex_le := fmt_hex(w_le.bytes_view())
			hex_be := fmt_hex(w_be.bytes_view())
			text_out = '${hex_le}|${hex_be}'
			unsafe {
				hex_le.free()
				hex_be.free()
			}
			out_after = text_out.clone()
			cursor_after = '${r_le.position()}|${r_be.position()}'
		}
		'varint_zigzag_extrema' {
			mut buf := []u8{len: 16}
			defer {
				unsafe { buf.free() }
			}
			out_before = fmt_hex(buf)
			n := codec.encode_svarint_into(min_i64, mut buf)!
			out_after = fmt_hex(buf)
			mut r := codec.new_reader(buf[..n], .little, lim)!
			cursor_before = '${r.position()}'
			decoded_s := r.read_svarint()!
			if decoded_s != min_i64 || !r.is_eof() {
				return error('svarint extrema mismatch')
			}
			decoded_u, un := codec.decode_uvarint(buf[..n])!
			if un != n {
				return error('uvarint length mismatch')
			}
			varint_hex := fmt_hex(buf[..n])
			text_out = '${decoded_u:016x}|${varint_hex}'
			unsafe { varint_hex.free() }
			cursor_after = '${r.position()}'
		}
		'varint_malformed' {
			samples_any := ctx.when_any(case_id, 'samples')!
			samples := decode_u8_samples(samples_any)!
			mut out_sentinel := [u8(0xaa), 0xbb, 0xcc, 0xdd]
			defer {
				unsafe {
					samples.free()
					out_sentinel.free()
				}
			}
			mut r := codec.new_reader(samples, .little, lim)!
			out_before = fmt_hex(out_sentinel)
			cursor_before = '${r.position()}'
			if _ := r.read_uvarint() {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			int_out = i64(r.position())
			out_after = fmt_hex(out_sentinel)
			cursor_after = '${r.position()}'
		}
		'frame_golden_roundtrip' {
			txt := ctx.when_str(case_id, 'text_arg')!
			msg_bytes := txt.bytes()
			mut empty_frame := []u8{len: 32}
			mut msg_frame := []u8{len: 64}
			defer {
				unsafe {
					msg_bytes.free()
					empty_frame.free()
					msg_frame.free()
				}
			}
			out_before = fmt_hex(msg_frame)
			empty_len := codec.encode_frame_into(mut empty_frame, []u8{}, .crc32c, lim)!
			empty_hex := fmt_hex(empty_frame[..empty_len])
			msg_len := codec.encode_frame_into(mut msg_frame, msg_bytes, .crc32c, lim)!
			out_after = fmt_hex(msg_frame)
			mut r := codec.new_reader(msg_frame[..msg_len], .little, lim)!
			cursor_before = '${r.position()}'
			fv, has_frame := codec.read_next_frame(mut r, .crc32c)!
			bool_out = has_frame && fv.checksum_verified && r.is_eof()
			payload_str := fv.payload.bytestr()
			text_out = '${empty_hex}|${payload_str}'
			unsafe {
				empty_hex.free()
				payload_str.free()
			}
			cursor_after = '${r.position()}'
		}
		'frame_tamper_byte' {
			txt := ctx.when_str(case_id, 'text_arg')!
			tamper_idx := int(ctx.when_int(case_id, 'int_arg')!)
			msg_bytes := txt.bytes()
			mut frame_buf := []u8{len: 64}
			mut out_sentinel := [u8(0xaa), 0xbb, 0xcc, 0xdd]
			defer {
				unsafe {
					msg_bytes.free()
					frame_buf.free()
					out_sentinel.free()
				}
			}
			fl := codec.encode_frame_into(mut frame_buf, msg_bytes, .crc32c, lim)!
			frame_buf[tamper_idx] ^= 0x01
			mut r := codec.new_reader(frame_buf[..fl], .little, lim)!
			out_before = fmt_hex(out_sentinel)
			cursor_before = '${r.position()}'
			if _, _ := codec.read_next_frame(mut r, .crc32c) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			out_after = fmt_hex(out_sentinel)
			cursor_after = '${r.position()}'
		}
		'frame_checksum_mismatch' {
			txt := ctx.when_str(case_id, 'text_arg')!
			msg_bytes := txt.bytes()
			mut frame_buf := []u8{len: 32}
			mut out_sentinel := [u8(0xaa), 0xbb, 0xcc, 0xdd]
			defer {
				unsafe {
					msg_bytes.free()
					frame_buf.free()
					out_sentinel.free()
				}
			}
			fl := codec.encode_frame_into(mut frame_buf, msg_bytes, .none_checksum, lim)!
			mut r := codec.new_reader(frame_buf[..fl], .little, lim)!
			out_before = fmt_hex(out_sentinel)
			cursor_before = '${r.position()}'
			if _, _ := codec.read_next_frame(mut r, .crc32c) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			out_after = fmt_hex(out_sentinel)
			cursor_after = '${r.position()}'
		}
		'frame_eof_vs_truncated' {
			txt := ctx.when_str(case_id, 'text_arg')!
			msg_bytes := txt.bytes()
			mut frame_buf := []u8{len: 32}
			mut out_sentinel := [u8(0xaa), 0xbb, 0xcc, 0xdd]
			defer {
				unsafe {
					msg_bytes.free()
					frame_buf.free()
					out_sentinel.free()
				}
			}
			fl := codec.encode_frame_into(mut frame_buf, msg_bytes, .crc32c, lim)!
			out_before = fmt_hex(out_sentinel)
			mut r := codec.new_reader(frame_buf[..fl], .little, lim)!
			cursor_before = '${r.position()}'
			_, has1 := codec.read_next_frame(mut r, .crc32c)!
			if !has1 {
				return error('expected first frame')
			}
			_, has2 := codec.read_next_frame(mut r, .crc32c)!
			bool_out = has2
			cursor_after = '${r.position()}'
			out_after = fmt_hex(out_sentinel)
			mut r_trunc := codec.new_reader(frame_buf[..4], .little, lim)!
			if _, _ := codec.read_next_frame(mut r_trunc, .crc32c) {
				return error('expected truncated header error')
			} else {
				text_out = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
		}
		'frame_oversize_header' {
			plen := u32(ctx.when_int(case_id, 'int_input')!)
			max_b := u64(ctx.when_int(case_id, 'int_limit')!)
			small_lim := codec.Limits{
				max_frame_bytes:   max_b
				max_nesting_depth: 16
				max_elements:      64
				max_string_bytes:  256
			}
			hdr := [
				u8(`C`),
				`D`,
				`C`,
				`F`,
				1,
				1,
				0,
				0,
				u8(plen & 0xff),
				u8((plen >> 8) & 0xff),
				u8((plen >> 16) & 0xff),
				u8((plen >> 24) & 0xff),
			]
			mut out_sentinel := [u8(0xaa), 0xbb, 0xcc, 0xdd]
			defer {
				unsafe {
					hdr.free()
					out_sentinel.free()
				}
			}
			mut r := codec.new_reader(hdr, .little, small_lim)!
			out_before = fmt_hex(out_sentinel)
			cursor_before = '${r.position()}'
			if _, _ := codec.read_next_frame(mut r, .crc32c) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			out_after = fmt_hex(out_sentinel)
			cursor_after = '${r.position()}'
		}
		'atomicity_and_unset' {
			short_src := [u8(1), 2]
			mut small_dst := [u8(0xaa), 0xbb]
			defer {
				unsafe {
					short_src.free()
					small_dst.free()
				}
			}
			out_before = fmt_hex(small_dst)
			mut r := codec.new_reader(short_src, .little, lim)!
			cursor_before = '${r.position()}'
			mut c1 := ''
			if _ := r.read_u32() {
			} else {
				c1 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			mut w := codec.new_writer_into(mut small_dst, .little, lim)!
			mut c2 := ''
			if _ := w.write_u32(0x12345678) {
			} else {
				c2 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			mut c3 := ''
			if _ := codec.new_reader(short_src, .unset, lim) {
			} else {
				c3 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			mut c4 := ''
			if _ := codec.new_reader(short_src, .little, codec.Limits{}) {
			} else {
				c4 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			bool_out = r.position() == 0 && w.written_len() == 0 && small_dst[0] == 0xaa
				&& small_dst[1] == 0xbb
			text_out = '${c1}|${c2}|${c3}|${c4}'
			unsafe {
				c1.free()
				c2.free()
				c3.free()
				c4.free()
			}
			out_after = fmt_hex(small_dst)
			cursor_after = '${r.position()}'
		}
		'varint_batch_roundtrip' {
			vals64 := [u64(0), 1, 42, 127, 128, 300, 16383, 16384, 2097152, u64(max_u32), u64(1) << 56,
				max_u64]
			vals32 := [u64(0), 1, 2, 3, 4, 5, 6, 127, 16383, 2097152, u64(max_u32)]
			mut enc64 := []u8{cap: 128}
			mut enc32 := []u8{cap: 64}
			mut scratch := []u8{len: 10}
			mut dst64 := []u64{len: 12, init: u64(0x55)}
			mut dst32 := []u32{len: 11, init: u32(0x55)}
			defer {
				unsafe {
					vals64.free()
					vals32.free()
					enc64.free()
					enc32.free()
					scratch.free()
					dst64.free()
					dst32.free()
				}
			}
			for v in vals64 {
				nb := codec.encode_uvarint_into(v, mut scratch)!
				for i := 0; i < nb; i++ {
					enc64 << scratch[i]
				}
			}
			for v in vals32 {
				nb := codec.encode_uvarint_into(v, mut scratch)!
				for i := 0; i < nb; i++ {
					enc32 << scratch[i]
				}
			}
			out_before = fmt_hex(unsafe { (&u8(dst64.data)).vbytes(dst64.len * int(sizeof(u64))) })
			out_before_32 := fmt_hex(unsafe { (&u8(dst32.data)).vbytes(dst32.len * int(sizeof(u32))) })
			old_ob := out_before
			out_before = '${old_ob}|${out_before_32}'
			unsafe {
				old_ob.free()
				out_before_32.free()
			}
			c64, b64 := codec.decode_u64_batch_into(enc64, mut dst64)!
			c32, b32 := codec.decode_u32_batch_into(enc32, mut dst32)!
			mut eq := c64 == vals64.len && b64 == enc64.len && c32 == vals32.len && b32 == enc32.len
			for i := 0; i < vals64.len && eq; i++ {
				if dst64[i] != vals64[i] {
					eq = false
				}
			}
			for i := 0; i < vals32.len && eq; i++ {
				if u64(dst32[i]) != vals32[i] {
					eq = false
				}
			}
			int_out = i64(c64)
			bool_out = eq
			text_out = '${c64}:${b64}|${c32}:${b32}'
			oa64 := fmt_hex(unsafe { (&u8(dst64.data)).vbytes(dst64.len * int(sizeof(u64))) })
			oa32 := fmt_hex(unsafe { (&u8(dst32.data)).vbytes(dst32.len * int(sizeof(u32))) })
			out_after = '${oa64}|${oa32}'
			unsafe {
				oa64.free()
				oa32.free()
			}
		}
		'varint_batch_malformed' {
			sentinel64 := u64(0xfeedfacecafebeef)
			sentinel32 := u32(0xdeadc0de)
			mut d64 := []u64{len: 16, init: sentinel64}
			mut d32 := []u32{len: 16, init: sentinel32}
			nc := [u8(1), 2, 3, 4, 5, 6, 7, 8, 9, 0x80, 0x00]
			ov64 := [u8(1), 2, 3, 4, 5, 6, 7, 8, 9, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
				0xff, 0x02]
			ov32 := [u8(1), 2, 3, 4, 5, 6, 7, 8, 9, 0xff, 0xff, 0xff, 0xff, 0x10]
			tr := [u8(1), 2, 3, 4, 5, 6, 7, 8, 9, 0x81]
			defer {
				unsafe {
					d64.free()
					d32.free()
					nc.free()
					ov64.free()
					ov32.free()
					tr.free()
				}
			}
			ob64 := fmt_hex(unsafe { (&u8(d64.data)).vbytes(d64.len * int(sizeof(u64))) })
			ob32 := fmt_hex(unsafe { (&u8(d32.data)).vbytes(d32.len * int(sizeof(u32))) })
			out_before = '${ob64}|${ob32}'
			unsafe {
				ob64.free()
				ob32.free()
			}
			mut c1 := ''
			mut c2 := ''
			mut c3 := ''
			mut c4 := ''
			mut c5 := ''
			mut c6 := ''
			mut c7 := ''
			mut c8 := ''
			if _, _ := codec.decode_u64_batch_into(nc, mut d64) {
			} else {
				c1 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			if _, _ := codec.decode_u64_batch_into(ov64, mut d64) {
			} else {
				c2 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			if _, _ := codec.decode_u64_batch_into(tr, mut d64) {
			} else {
				c3 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			alias64 := unsafe { (&u8(d64.data)).vbytes(8) }
			if _, _ := codec.decode_u64_batch_into(alias64, mut d64) {
			} else {
				c4 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			if _, _ := codec.decode_u32_batch_into(nc, mut d32) {
			} else {
				c5 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			if _, _ := codec.decode_u32_batch_into(ov32, mut d32) {
			} else {
				c6 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			if _, _ := codec.decode_u32_batch_into(tr, mut d32) {
			} else {
				c7 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			alias32 := unsafe { (&u8(d32.data)).vbytes(8) }
			if _, _ := codec.decode_u32_batch_into(alias32, mut d32) {
			} else {
				c8 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			mut intact := true
			for v in d64 {
				if v != sentinel64 {
					intact = false
				}
			}
			for v in d32 {
				if v != sentinel32 {
					intact = false
				}
			}
			bool_out = intact
			text_out = '${c1}|${c2}|${c3}|${c4}|${c5}|${c6}|${c7}|${c8}'
			unsafe {
				c1.free()
				c2.free()
				c3.free()
				c4.free()
				c5.free()
				c6.free()
				c7.free()
				c8.free()
			}
			oa64 := fmt_hex(unsafe { (&u8(d64.data)).vbytes(d64.len * int(sizeof(u64))) })
			oa32 := fmt_hex(unsafe { (&u8(d32.data)).vbytes(d32.len * int(sizeof(u32))) })
			out_after = '${oa64}|${oa32}'
			unsafe {
				oa64.free()
				oa32.free()
			}
		}
		else {
			return error('unsupported operation: ${op}')
		}
	}

	if out_before != out_after {
		observed_writes << 'out'
	}
	if cursor_before != cursor_after {
		observed_writes << 'cursor'
	}

	mut out_frame := map[string]json2.Any{}
	out_frame['before'] = json2.Any(out_before)
	out_frame['after'] = json2.Any(out_after)
	mut cursor_frame := map[string]json2.Any{}
	cursor_frame['before'] = json2.Any(cursor_before)
	cursor_frame['after'] = json2.Any(cursor_after)
	mut frame_map := map[string]json2.Any{}
	frame_map['out'] = json2.Any(out_frame)
	frame_map['cursor'] = json2.Any(cursor_frame)
	frame_json := json2.Any(frame_map).json_str()
	defer {
		unsafe { frame_json.free() }
	}
	ctx.check_frame(case_id, frame_json)!

	mut obs_map := map[string]json2.Any{}
	obs_map['ok'] = json2.Any(ok)
	obs_map['error_code'] = json2.Any(err_code)
	obs_map['category'] = json2.Any(category)
	obs_map['int_output'] = json2.Any(int_out)
	obs_map['bool_output'] = json2.Any(bool_out)
	obs_map['text_output'] = json2.Any(text_out)
	obs := json2.Any(obs_map).json_str()
	defer {
		unsafe {
			obs.free()
			if err_code != '' {
				err_code.free()
			}
			if text_out != '' {
				text_out.free()
			}
		}
	}
	ctx.check_projection(case_id, obs)!
	if !ctx.in_mutation {
		payload := json2.decode[json2.Any](obs)!
		ctx.record_observation_with_writes(case_id, payload, observed_writes)
	}
}

fn test_codec_core_contract() ! {
	cases := [
		'endian-roundtrip-le-and-be',
		'varint-canonical-and-zigzag-extrema',
		'varint-overlong-non-canonical-rejected',
		'varint-byte10-overflow-rejected',
		'frame-empty-crc32c-golden-and-roundtrip',
		'frame-payload-byte-tamper-rejected',
		'frame-checksum-downgrade-rejected',
		'frame-clean-eof-vs-truncated-header',
		'frame-oversize-header-rejected-before-alloc',
		'in-memory-reader-writer-error-atomicity-and-unset-policy',
		'varint-batch-u64-and-u32-roundtrip',
		'varint-batch-malformed-error-atomic',
	]
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'codec-core'
		test:     'tools.drift.tests.codec_core_drift_test#test_codec_core_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_codec_core_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
