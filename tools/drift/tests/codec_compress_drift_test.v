module main

import base.errors
import base.resources
import codec.compress as ccomp
import drift_v
import kernels.bytes
import x.json2

fn hex_nibble(b u8) !u8 {
	if b >= `0` && b <= `9` {
		return b - `0`
	}
	if b >= `a` && b <= `f` {
		return b - `a` + 10
	}
	if b >= `A` && b <= `F` {
		return b - `A` + 10
	}
	return error('invalid hex nibble')
}

fn decode_hex_bytes(s string) ![]u8 {
	if (s.len % 2) != 0 {
		return error('odd hex length')
	}
	mut out := []u8{len: s.len / 2}
	for i := 0; i < out.len; i++ {
		hi := hex_nibble(s[i * 2])!
		lo := hex_nibble(s[i * 2 + 1])!
		out[i] = (hi << 4) | lo
	}
	return out
}

fn fmt_u8_slice(vals []u8) string {
	mut parts := []string{cap: vals.len}
	defer {
		unsafe {
			parts.free()
		}
	}
	for v in vals {
		parts << '${v}'
	}
	return parts.join(',')
}

fn default_compress_limits() ccomp.Limits {
	return ccomp.Limits{
		max_input_bytes:       65536
		max_output_bytes:      65536
		max_expansion_ratio:   1000
		min_ratio_check_bytes: 64
		max_memory_bytes:      131072
		max_dictionary_bytes:  4096
	}
}

fn run_codec_compress_case(mut ctx drift_v.DriftContext, case_id string) ! {
	op := ctx.when_str(case_id, 'operation')!
	mut ok := true
	mut err_code := ''
	mut category := ''
	mut int_out := i64(0)
	mut bool_out := false
	mut bool_sec := false
	mut text_out := ''
	mut observed_writes := []string{}
	mut out_before := 'empty'
	mut out_after := 'empty'
	mut budget_before := '0'
	mut budget_after := '0'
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
			if budget_before != '0' {
				budget_before.free()
			}
			if budget_after != '0' {
				budget_after.free()
			}
		}
	}

	match op {
		'decode_golden_zlib_gzip' {
			observed_writes << 'out'
			z_hex := ctx.when_str(case_id, 'text_arg')!
			g_hex := ctx.when_str(case_id, 'text_secondary')!
			z_bytes := decode_hex_bytes(z_hex)!
			g_bytes := decode_hex_bytes(g_hex)!
			defer {
				unsafe {
					z_bytes.free()
					g_bytes.free()
				}
			}
			lim := default_compress_limits()
			mut z_out := ccomp.decode(z_bytes, .zlib, lim)!
			defer {
				z_out.destroy()
			}
			mut g_out := ccomp.decode(g_bytes, .gzip, lim)!
			defer {
				g_out.destroy()
			}
			zs := z_out.bytes().bytestr()
			gs := g_out.bytes().bytestr()
			defer {
				unsafe {
					zs.free()
					gs.free()
				}
			}
			text_out = '${zs}|${gs}'
		}
		'roundtrip_all_five' {
			observed_writes << 'out'
			lim := default_compress_limits()
			payload := 'codec.compress roundtrip verification payload 0123456789!'.bytes()
			defer {
				unsafe { payload.free() }
			}
			algos := [ccomp.Algorithm.deflate, .zlib, .gzip, .lz4_frame, .snappy_frame]
			mut passed := 0
			for algo in algos {
				mut enc := ccomp.encode(payload, algo, .fast, lim)!
				mut dec := ccomp.decode(enc.bytes(), algo, lim)!
				if bytes.equal_bytes(dec.bytes(), payload) {
					passed++
				}
				dec.destroy()
				enc.destroy()
			}
			int_out = i64(passed)
			bool_out = passed == 5
		}
		'streaming_chunks_and_truncation' {
			observed_writes << 'out'
			chunk_sz := int(ctx.when_int(case_id, 'int_arg')!)
			lim := default_compress_limits()
			payload := 'streaming chunked decoder verification payload!'.bytes()
			defer {
				unsafe { payload.free() }
			}
			mut enc := ccomp.encode(payload, .zlib, .fast, lim)!
			defer {
				enc.destroy()
			}
			enc_bytes := enc.bytes()
			mut dec := ccomp.new_decoder(.zlib, lim)!
			defer {
				dec.destroy()
			}
			mut out_buf := []u8{cap: payload.len}
			mut scratch := []u8{len: 16}
			defer {
				unsafe {
					out_buf.free()
					scratch.free()
				}
			}
			mut pos := 0
			for pos < enc_bytes.len {
				end := if pos + chunk_sz < enc_bytes.len { pos + chunk_sz } else { enc_bytes.len }
				_ = dec.feed(enc_bytes[pos..end])!
				for {
					n := dec.read(mut scratch)!
					if n == 0 {
						break
					}
					for i in 0 .. n {
						out_buf << scratch[i]
					}
				}
				pos = end
			}
			dec.finish()!
			for {
				n := dec.read(mut scratch)!
				if n == 0 {
					break
				}
				for i in 0 .. n {
					out_buf << scratch[i]
				}
			}
			bool_out = dec.is_finished() && bytes.equal_bytes(out_buf, payload)

			mut dec_trunc := ccomp.new_decoder(.zlib, lim)!
			defer {
				dec_trunc.destroy()
			}
			_ = dec_trunc.feed(enc_bytes[..enc_bytes.len - 2])!
			if _ := dec_trunc.finish() {
			} else {
				text_out = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
		}
		'corrupt_zlib_checksum' {
			z_hex := ctx.when_str(case_id, 'text_arg')!
			z_bytes := decode_hex_bytes(z_hex)!
			defer {
				unsafe { z_bytes.free() }
			}
			lim := default_compress_limits()
			mut dst := []u8{len: 32, init: u8(0x55)}
			defer {
				unsafe { dst.free() }
			}
			out_before = fmt_u8_slice(dst)
			if _ := ccomp.decode_into(mut dst, z_bytes, .zlib, lim) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			out_after = fmt_u8_slice(dst)
		}
		'bomb_output_cap' {
			in_len := int(ctx.when_int(case_id, 'int_input')!)
			out_cap := u64(ctx.when_int(case_id, 'int_limit')!)
			zeros := []u8{len: in_len}
			defer {
				unsafe { zeros.free() }
			}
			enc_lim := default_compress_limits()
			mut enc := ccomp.encode(zeros, .deflate, .fast, enc_lim)!
			defer {
				enc.destroy()
			}
			bomb_lim := ccomp.Limits{
				max_input_bytes:       65536
				max_output_bytes:      out_cap
				max_expansion_ratio:   100000
				min_ratio_check_bytes: 1
				max_memory_bytes:      65536
				max_dictionary_bytes:  1024
			}
			mut dst := []u8{len: int(out_cap), init: u8(0x33)}
			defer {
				unsafe { dst.free() }
			}
			out_before = fmt_u8_slice(dst)
			if _ := ccomp.decode_into(mut dst, enc.bytes(), .deflate, bomb_lim) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			out_after = fmt_u8_slice(dst)
		}
		'bomb_ratio_cap' {
			in_len := int(ctx.when_int(case_id, 'int_input')!)
			ratio_cap := u32(ctx.when_int(case_id, 'int_limit')!)
			zeros := []u8{len: in_len}
			defer {
				unsafe { zeros.free() }
			}
			enc_lim := default_compress_limits()
			mut enc := ccomp.encode(zeros, .deflate, .fast, enc_lim)!
			defer {
				enc.destroy()
			}
			bomb_lim := ccomp.Limits{
				max_input_bytes:       65536
				max_output_bytes:      65536
				max_expansion_ratio:   ratio_cap
				min_ratio_check_bytes: 64
				max_memory_bytes:      65536
				max_dictionary_bytes:  1024
			}
			mut dst := []u8{len: 16, init: u8(0x44)}
			defer {
				unsafe { dst.free() }
			}
			out_before = fmt_u8_slice(dst)
			if _ := ccomp.decode_into(mut dst, enc.bytes(), .deflate, bomb_lim) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			out_after = fmt_u8_slice(dst)
		}
		'budget_live_retention' {
			observed_writes << 'out'
			observed_writes << 'budget'
			stream_len := int(ctx.when_int(case_id, 'int_input')!)
			hard_lim := u64(ctx.when_int(case_id, 'int_limit')!)
			lim := default_compress_limits()
			payload := []u8{len: stream_len, init: u8(0x61)}
			defer {
				unsafe { payload.free() }
			}
			mut enc := ccomp.encode(payload, .lz4_frame, .fast, lim)!
			defer {
				enc.destroy()
			}
			mut budget := resources.new_budget(resources.BudgetOptions{
				limits:            resources.Limits{
					soft: resources.finite_limit(hard_lim)
					hard: resources.finite_limit(hard_lim)
				}
				max_active_leases: 8
			})!
			defer {
				budget.destroy()
			}
			mut first := ccomp.decode_with_budget(enc.bytes(), .lz4_frame, lim, mut budget)!
			live_ok := first.budget_bytes() >= u64(stream_len)
				&& budget.used() >= u64(stream_len)
			if mut second := ccomp.decode_with_budget(enc.bytes(), .lz4_frame, lim, mut budget) {
				second.destroy()
			} else {
				text_out = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			first.destroy()
			int_out = i64(budget.used())
			bool_out = live_ok && int_out == 0
		}
		'dict_roundtrip' {
			observed_writes << 'out'
			lim := default_compress_limits()
			s1 := 'header: application/json; charset=utf-8; status=200 OK; body=alpha'.bytes()
			s2 := 'header: application/json; charset=utf-8; status=200 OK; body=beta'.bytes()
			samples := [s1, s2]
			defer {
				unsafe {
					s1.free()
					s2.free()
					samples.free()
				}
			}
			mut dict := ccomp.train_dictionary(samples, 64, lim)!
			defer {
				dict.destroy()
			}
			mut env := dict.serialize()!
			defer {
				env.destroy()
			}
			mut parsed := ccomp.parse_dictionary(env.bytes(), lim)!
			defer {
				parsed.destroy()
			}
			bool_sec = parsed.id() == dict.id() && parsed.len() == dict.len()
			mut enc := ccomp.encode_with_dictionary(s1, &dict, .fast, lim)!
			defer {
				enc.destroy()
			}
			mut dec := ccomp.decode_with_dictionary(enc.bytes(), &parsed, lim)!
			defer {
				dec.destroy()
			}
			bool_out = bytes.equal_bytes(dec.bytes(), s1)
		}
		'dict_mismatch' {
			lim := default_compress_limits()
			s1 := 'alpha_dictionary_corpus_sample_001'.bytes()
			s2 := 'omega_different_corpus_sample_999'.bytes()
			arr1 := [s1]
			arr2 := [s2]
			defer {
				unsafe {
					s1.free()
					s2.free()
					arr1.free()
					arr2.free()
				}
			}
			mut d1 := ccomp.train_dictionary(arr1, 32, lim)!
			defer {
				d1.destroy()
			}
			mut d2 := ccomp.train_dictionary(arr2, 32, lim)!
			defer {
				d2.destroy()
			}
			mut enc := ccomp.encode_with_dictionary(s1, &d1, .fast, lim)!
			defer {
				enc.destroy()
			}
			if mut dec := ccomp.decode_with_dictionary(enc.bytes(), &d2, lim) {
				dec.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'invalid_algo' {
			lim := default_compress_limits()
			src := [u8(1), 2, 3]
			mut dst := []u8{len: 8, init: u8(0x22)}
			defer {
				unsafe {
					src.free()
					dst.free()
				}
			}
			out_before = fmt_u8_slice(dst)
			if _ := ccomp.decode_into(mut dst, src, .unset, lim) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			out_after = fmt_u8_slice(dst)
		}
		else {
			return error('unsupported operation: ${op}')
		}
	}

	if observed_writes.len < 2 {
		mut frame_map := map[string]json2.Any{}
		if 'out' !in observed_writes {
			mut out_frame := map[string]json2.Any{}
			out_frame['before'] = json2.Any(out_before)
			out_frame['after'] = json2.Any(out_after)
			frame_map['out'] = json2.Any(out_frame)
		}
		if 'budget' !in observed_writes {
			mut budget_frame := map[string]json2.Any{}
			budget_frame['before'] = json2.Any(budget_before)
			budget_frame['after'] = json2.Any(budget_after)
			frame_map['budget'] = json2.Any(budget_frame)
		}
		frame_json := json2.Any(frame_map).json_str()
		defer {
			unsafe { frame_json.free() }
		}
		ctx.check_frame(case_id, frame_json)!
	}

	mut obs_map := map[string]json2.Any{}
	obs_map['ok'] = json2.Any(ok)
	obs_map['error_code'] = json2.Any(err_code)
	obs_map['category'] = json2.Any(category)
	obs_map['int_output'] = json2.Any(int_out)
	obs_map['bool_output'] = json2.Any(bool_out)
	obs_map['bool_secondary'] = json2.Any(bool_sec)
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

fn test_codec_compress_contract() ! {
	cases := [
		'independent-zlib-and-gzip-golden-vectors-decoded',
		'roundtrip-all-five-standard-formats',
		'streaming-decoder-1byte-chunks-finish-and-truncation',
		'corrupt-zlib-checksum-rejected',
		'decompression-bomb-output-cap-rejected',
		'decompression-bomb-ratio-cap-rejected',
		'budget-retains-live-output-lease-until-destroy',
		'lz4-dictionary-roundtrip-and-envelope-verify',
		'lz4-dictionary-mismatch-rejected',
		'unset-algorithm-or-invalid-limits-rejected',
	]
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'codec-compress'
		test:     'tools.drift.tests.codec_compress_drift_test#test_codec_compress_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_codec_compress_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
