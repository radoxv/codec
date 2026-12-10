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
