module main

import base.errors
import codec.text
import drift_v
import x.json2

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

fn hex_encode(vals []u8) string {
	hex_chars := '0123456789abcdef'
	mut out := []u8{len: vals.len * 2}
	for i, b in vals {
		out[i * 2] = hex_chars[int(b >> 4)]
		out[i * 2 + 1] = hex_chars[int(b & 0x0f)]
	}
	return out.bytestr()
}

fn run_codec_text_case(mut ctx drift_v.DriftContext, case_id string) ! {
	op := ctx.when_str(case_id, 'operation')!
	mut ok := true
	mut err_code := ''
	mut category := ''
	mut int_out := i64(0)
	mut int_sec := i64(0)
	mut bool_out := false
	mut bool_sec := false
	mut text_out := ''
	mut observed_writes := []string{}
	mut check_frame_needed := true
	mut frame_before := 'empty'
	mut frame_after := 'empty'
	defer {
		unsafe {
			if ctx.in_mutation && observed_writes.cap > 0 {
				observed_writes.free()
			}
			if frame_before != 'empty' {
				frame_before.free()
			}
			if frame_after != 'empty' {
				frame_after.free()
			}
		}
	}

	match op {
		'view_valid' {
			samples_any := ctx.when_any(case_id, 'samples')!
			samples := decode_u8_samples(samples_any)!
			defer {
				unsafe { samples.free() }
			}
			tv := text.view_bytes(samples)!
			int_out = i64(tv.byte_len())
			int_sec = i64(tv.codepoint_count())
		}
		'view_invalid_utf8' {
			samples_any := ctx.when_any(case_id, 'samples')!
			samples := decode_u8_samples(samples_any)!
			defer {
				unsafe { samples.free() }
			}
			if _ := text.view_bytes(samples) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'slice_mid_codepoint' {
			samples_any := ctx.when_any(case_id, 'samples')!
			samples := decode_u8_samples(samples_any)!
			defer {
				unsafe { samples.free() }
			}
			off := int(ctx.when_int(case_id, 'int_arg')!)
			tv := text.view_bytes(samples)!
			if _ := tv.slice_bytes(off, samples.len) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'slice_oob' {
			start := int(ctx.when_int(case_id, 'int_input')!)
			end := int(ctx.when_int(case_id, 'int_arg')!)
			tv := text.view('abc')!
			if _ := tv.slice_bytes(start, end) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'grapheme_boundaries' {
			sample := '\r\n' + 'e\u0301' + '👩\u200d🔬' + '🇺🇸'
			defer {
				unsafe { sample.free() }
			}
			tv := text.view(sample)!
			mut it := tv.graphemes()
			mut spans := []string{cap: 4}
			defer {
				unsafe { spans.free() }
			}
			for g in it {
				spans << '${g.start}:${g.end}'
			}
			int_out = i64(spans.len)
			joined := spans.join(',')
			defer {
				unsafe { joined.free() }
			}
			text_out = '${text.unicode_version}|${joined}'
		}
		'normalize_nfc_nfd_golden' {
			check_frame_needed = false
			observed_writes << 'out'
			lim := text.TextLimits{
				max_output_bytes:  64
				max_combining_run: 32
			}
			tv_decomposed := text.view('e\u0301')!
			tv_composed := text.view('\u00e9')!
			mut nfc_dst := []u8{len: 2}
			mut nfd_dst := []u8{len: 3}
			defer {
				unsafe {
					nfc_dst.free()
					nfd_dst.free()
				}
			}
			n_nfc := text.normalize_into(tv_decomposed, .nfc, mut nfc_dst, lim)!
			n_nfd := text.normalize_into(tv_composed, .nfd, mut nfd_dst, lim)!
			bool_out = n_nfc == 2 && n_nfd == 3
			h_nfc := hex_encode(nfc_dst[..n_nfc])
			h_nfd := hex_encode(nfd_dst[..n_nfd])
			defer {
				unsafe {
					h_nfc.free()
					h_nfd.free()
				}
			}
			text_out = '${h_nfc}|${h_nfd}'
		}
		'normalize_hangul' {
			check_frame_needed = false
			observed_writes << 'out'
			lim := text.TextLimits{
				max_output_bytes:  64
				max_combining_run: 32
			}
			src := '한글'
			tv_src := text.view(src)!
			mut nfd_owned := text.normalize(tv_src, .nfd, lim)!
			defer {
				nfd_owned.destroy()
			}
			int_out = i64(nfd_owned.as_bytes().len)
			mut nfc_dst := []u8{len: src.len}
			defer {
				unsafe { nfc_dst.free() }
			}
			nfd_view := nfd_owned.as_view()!
			n_nfc := text.normalize_into(nfd_view, .nfc, mut nfc_dst, lim)!
			bool_out = n_nfc == src.len && nfc_dst.bytestr() == src
		}
		'normalize_nfkc_golden' {
			check_frame_needed = false
			observed_writes << 'out'
			lim := text.TextLimits{
				max_output_bytes:  64
				max_combining_run: 32
			}
			tv_fi := text.view('\ufb01')!
			mut nfkc_1 := text.normalize(tv_fi, .nfkc, lim)!
			defer {
				nfkc_1.destroy()
			}
			v1 := nfkc_1.as_view()!
			mut nfkc_2 := text.normalize(v1, .nfkc, lim)!
			defer {
				nfkc_2.destroy()
			}
			bool_out = nfkc_1.as_str() == nfkc_2.as_str()
			text_out = hex_encode(nfkc_1.as_bytes())
		}
		'combining_run_bomb' {
			n_marks := int(ctx.when_int(case_id, 'int_input')!)
			max_run := int(ctx.when_int(case_id, 'int_limit')!)
			mut raw := []u8{cap: 1 + n_marks * 2}
			defer {
				unsafe { raw.free() }
			}
			raw << `a`
			for _ in 0 .. n_marks {
				raw << 0xcc
				raw << 0x81
			}
			tv := text.view_bytes(raw)!
			lim := text.TextLimits{
				max_output_bytes:  64
				max_combining_run: max_run
			}
			mut dst := []u8{len: 16, init: u8(0xaa)}
			defer {
				unsafe { dst.free() }
			}
			frame_before = fmt_u8_slice(dst)
			if _ := text.normalize_into(tv, .nfc, mut dst, lim) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			frame_after = fmt_u8_slice(dst)
			mut untouched := true
			for b in dst {
				if b != 0xaa {
					untouched = false
					break
				}
			}
			bool_out = untouched
		}
		'locale_compare_and_confusables' {
			tr := text.parse_locale('tr')!
			en := text.parse_locale('en-US')!
			tv_upper_i := text.view('I')!
			tv_dotless_i := text.view('\u0131')!
			tv_dotted_upper_i := text.view('\u0130')!
			tv_lower_i := text.view('i')!
			cmp1 := tr.compare(tv_upper_i, tv_dotless_i, .turkic_case_fold)!
			cmp2 := tr.compare(tv_dotted_upper_i, tv_lower_i, .turkic_case_fold)!
			bool_out = cmp1 == 0 && cmp2 == 0

			tv_lat_a := text.view('a')!
			tv_cyr_a := text.view('\u0430')!
			cmp_conf := en.compare(tv_lat_a, tv_cyr_a, .ascii_case_fold)!
			bool_sec = cmp_conf == 0

			mut c1 := ''
			if _ := en.compare(tv_upper_i, tv_dotless_i, .turkic_case_fold) {
			} else {
				c1 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			mut c2 := ''
			if _ := text.parse_locale('invalid_tag!') {
			} else {
				c2 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			text_out = '${c1}|${c2}'
			unsafe {
				c1.free()
				c2.free()
			}
		}
		else {
			return error('unsupported operation: ${op}')
		}
	}

	if check_frame_needed {
		mut out_frame := map[string]json2.Any{}
		out_frame['before'] = json2.Any(frame_before)
		out_frame['after'] = json2.Any(frame_after)
		mut frame_map := map[string]json2.Any{}
		frame_map['out'] = json2.Any(out_frame)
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
	obs_map['int_secondary'] = json2.Any(int_sec)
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

fn test_codec_text_contract() ! {
	cases := [
		'textview-valid-utf8-and-codepoint-count',
		'textview-invalid-utf8-rejected',
		'slice-bytes-mid-codepoint-rejected',
		'slice-bytes-negative-or-reversed-rejected',
		'grapheme-uax29-exact-boundaries-and-unicode-version',
		'normalize-nfc-and-nfd-golden-bytes',
		'normalize-hangul-algorithmic-roundtrip',
		'normalize-nfkc-compatibility-golden-and-idempotence',
		'combining-run-limit-exceeded-rejected',
		'locale-turkic-non-turkic-and-confusable-non-equal',
	]
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'codec-text'
		test:     'tools.drift.tests.codec_text_drift_test#test_codec_text_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_codec_text_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
