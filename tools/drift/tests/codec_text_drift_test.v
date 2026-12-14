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
	defer {
		unsafe { out.free() }
	}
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
		'profile_unset_rejected' {
			tv := text.view('abc')!
			lim := text.TextLimits{
				max_output_bytes:  64
				max_combining_run: 8
			}
			mut dst := []u8{len: 8, init: u8(0xbb)}
			defer {
				unsafe { dst.free() }
			}
			frame_before = fmt_u8_slice(dst)
			mut c_ver := ''
			if _ := text.UnicodeProfile.unset.version() {
			} else {
				c_ver = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			mut c_hash := ''
			if _ := text.UnicodeProfile.unset.table_hash() {
			} else {
				c_hash = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			mut c_gr := ''
			if _ := tv.graphemes_with_profile(.unset) {
			} else {
				c_gr = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			mut c_norm := ''
			if _ := text.normalize_into_with_profile(tv, .nfc, .unset, mut dst, lim) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				c_norm = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			frame_after = fmt_u8_slice(dst)
			mut untouched := true
			for b in dst {
				if b != 0xbb {
					untouched = false
					break
				}
			}
			bool_out = untouched
			text_out = '${c_ver}|${c_hash}|${c_gr}|${c_norm}'
			unsafe {
				c_ver.free()
				c_hash.free()
				c_gr.free()
				c_norm.free()
			}
		}
		'profile_hashes' {
			v16 := text.UnicodeProfile.u16_0.version()!
			v18 := text.UnicodeProfile.u18_0.version()!
			h16 := text.UnicodeProfile.u16_0.table_hash()!
			h18 := text.UnicodeProfile.u18_0.table_hash()!
			hex16 := text.UnicodeProfile.u16_0.table_hash_hex()!
			hex18 := text.UnicodeProfile.u18_0.table_hash_hex()!
			int_out = i64(hex16.len)
			bool_out = h16 != h18 && hex16 != hex18 && hex18.len == 64
			ccc16 := text.UnicodeProfile.u16_0.combining_class(0x05c8)!
			ccc18 := text.UnicodeProfile.u18_0.combining_class(0x05c8)!
			bool_sec = ccc16 == 0 && ccc18 == 10 && text.unicode_version == '16.0.0'
			text_out = '${v16}|${v18}'
		}
		'profile_u18_normalize_diff' {
			check_frame_needed = false
			observed_writes << 'out'
			lim := text.TextLimits{
				max_output_bytes:  64
				max_combining_run: 32
			}
			tv1 := text.view('\u209D')!
			mut o1_16 := text.normalize_with_profile(tv1, .nfkc, .u16_0, lim)!
			defer { o1_16.destroy() }
			mut o1_18 := text.normalize_with_profile(tv1, .nfkc, .u18_0, lim)!
			defer { o1_18.destroy() }

			tv2 := text.view('\U0001D6A6')!
			mut o2_16 := text.normalize_with_profile(tv2, .nfkc, .u16_0, lim)!
			defer { o2_16.destroy() }
			mut o2_18 := text.normalize_with_profile(tv2, .nfkc, .u18_0, lim)!
			defer { o2_18.destroy() }

			tv3 := text.view('\u05C9\u05C8')!
			mut o3_16 := text.normalize_with_profile(tv3, .nfc, .u16_0, lim)!
			defer { o3_16.destroy() }
			mut o3_18 := text.normalize_with_profile(tv3, .nfc, .u18_0, lim)!
			defer { o3_18.destroy() }

			bool_out = o1_16.as_str() != o1_18.as_str() && o2_16.as_str() != o2_18.as_str()
				&& o3_16.as_str() != o3_18.as_str()
			h1a := hex_encode(o1_16.as_bytes())
			h1b := hex_encode(o1_18.as_bytes())
			h2a := hex_encode(o2_16.as_bytes())
			h2b := hex_encode(o2_18.as_bytes())
			h3a := hex_encode(o3_16.as_bytes())
			h3b := hex_encode(o3_18.as_bytes())
			defer {
				unsafe {
					h1a.free()
					h1b.free()
					h2a.free()
					h2b.free()
					h3a.free()
					h3b.free()
				}
			}
			text_out = '${h1a}:${h1b}|${h2a}:${h2b}|${h3a}:${h3b}'
		}
		'profile_u18_grapheme_overrides' {
			samples := ['\u2605\u200D\u2605', '\U00011A3Aa', '\u1000\u1039\u1000', '\u094D\u0915']
			defer {
				unsafe { (&array(&samples)).free() }
			}
			mut c16 := []string{cap: 4}
			mut c18 := []string{cap: 4}
			defer {
				unsafe {
					c16.free()
					c18.free()
				}
			}
			for s in samples {
				tv := text.view(s)!
				mut it16 := tv.graphemes_with_profile(.u16_0)!
				mut n16 := 0
				for _ in it16 {
					n16++
				}
				c16 << '${n16}'
				mut it18 := tv.graphemes_with_profile(.u18_0)!
				mut n18 := 0
				for _ in it18 {
					n18++
				}
				c18 << '${n18}'
			}
			int_out = i64(samples.len)
			j16 := c16.join(',')
			j18 := c18.join(',')
			defer {
				unsafe {
					j16.free()
					j18.free()
				}
			}
			text_out = '${j16}|${j18}'
		}
		'normalize_fast_path_parity' {
			check_frame_needed = false
			observed_writes << 'out'
			lim := text.TextLimits{
				max_output_bytes:  128
				max_combining_run: 32
			}
			tv_ascii := text.view('Hello, ASCII 123!')!
			tv_latin := text.view('Café résumé')!
			tv_nfd_mono := text.view('e\u0323\u0301')!
			tv_maybe := text.view('e\u0301')!
			mut dst := []u8{len: 64}
			defer {
				unsafe { dst.free() }
			}
			n_a := text.normalize_into_with_profile(tv_ascii, .nfc, .u18_0, mut dst, lim)!
			ok_a := n_a == tv_ascii.byte_len()
				&& unsafe { tos(&u8(dst.data), n_a) } == 'Hello, ASCII 123!'
			n_l := text.normalize_into_with_profile(tv_latin, .nfc, .u16_0, mut dst, lim)!
			ok_l := n_l == tv_latin.byte_len()
				&& unsafe { tos(&u8(dst.data), n_l) } == 'Café résumé'
			n_m := text.normalize_into_with_profile(tv_nfd_mono, .nfd, .u18_0, mut dst, lim)!
			ok_m := n_m == tv_nfd_mono.byte_len()
				&& unsafe { tos(&u8(dst.data), n_m) } == 'e\u0323\u0301'
			n_fb := text.normalize_into_with_profile(tv_maybe, .nfc, .u16_0, mut dst, lim)!
			ok_fb := n_fb == 2 && unsafe { tos(&u8(dst.data), n_fb) } == '\u00e9'
			bool_out = ok_a && ok_l && ok_m && ok_fb

			mut c_lim := ''
			if _ := text.normalize_into_with_profile(tv_ascii, .nfc, .u16_0, mut dst, text.TextLimits{
				max_output_bytes:  4
				max_combining_run: 4
			}) {
			} else {
				c_lim = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			tv_1fa7 := text.view('\u1FA7')!
			mut c_run := ''
			if _ := text.normalize_into_with_profile(tv_1fa7, .nfc, .u16_0, mut dst, text.TextLimits{
				max_output_bytes:  64
				max_combining_run: 2
			}) {
			} else {
				c_run = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			mut tiny := []u8{len: 2, init: u8(0xdd)}
			defer {
				unsafe { tiny.free() }
			}
			mut c_buf := ''
			if _ := text.normalize_into_with_profile(tv_ascii, .nfc, .u18_0, mut tiny, lim) {
			} else {
				c_buf = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			bool_sec = tiny[0] == 0xdd && tiny[1] == 0xdd
			text_out = '${c_lim}|${c_run}|${c_buf}'
			unsafe {
				c_lim.free()
				c_run.free()
				c_buf.free()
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
		'profile-unset-rejected',
		'profile-u16-u18-versions-and-distinct-table-hashes',
		'profile-u18-compat-and-ccc-overrides',
		'profile-u18-negative-grapheme-overrides-and-gb9c',
		'normalize-fast-path-ascii-and-quick-check-parity',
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
