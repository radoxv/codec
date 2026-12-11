module text

import base.errors
import kernels.bytes

fn test_unicode_version_and_limits() {
	assert unicode_version == '16.0.0'
	bad1 := TextLimits{
		max_output_bytes:  0
		max_combining_run: 8
	}
	bad1.validate() or {
		assert errors.code_of(err) == err_invalid_limits
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		bad2 := TextLimits{
			max_output_bytes:  64
			max_combining_run: 0
		}
		bad2.validate() or {
			assert errors.code_of(err) == err_invalid_limits
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			good := TextLimits{
				max_output_bytes:  64
				max_combining_run: 8
			}
			good.validate() or {
				errors.destroy_error_payload(err)
				unsafe {
					err.free()
				}
				assert false
			}
			return
		}
		assert false
	}
	assert false
}

fn test_textview_valid_and_codepoints() {
	mut raw := [u8(104), 105, 226, 130, 172, 240, 159, 154, 128] // "hi€🚀"
	defer {
		unsafe {
			raw.free()
		}
	}
	tv := view_bytes(raw) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert tv.is_valid()
	assert tv.byte_len() == 9
	assert tv.codepoint_count() == 4
	assert tv.as_str() == 'hi€🚀'
	assert bytes.equal_bytes(tv.as_bytes(), raw)

	mut cps := []u32{cap: 4}
	defer {
		unsafe {
			cps.free()
		}
	}
	for sp in tv.codepoints() {
		cps << sp.cp
	}
	assert cps.len == 4
	assert cps[0] == u32(`h`)
	assert cps[1] == u32(`i`)
	assert cps[2] == 0x20ac
	assert cps[3] == 0x1f680

	empty := view('') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert empty.is_valid()
	assert empty.byte_len() == 0
	assert empty.codepoint_count() == 0
}

fn test_textview_invalid_utf8_rejected() {
	mut surrogate := [u8(65), 237, 160, 128] // 'A' + U+D800
	mut overlong := [u8(0xc0), 0xaf]
	mut truncated := [u8(0xe2), 0x82]
	defer {
		unsafe {
			surrogate.free()
			overlong.free()
			truncated.free()
		}
	}
	if _ := view_bytes(surrogate) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_utf8
		assert errors.category_of(err) == .invalid_input
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	if _ := view_bytes(overlong) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_utf8
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	if _ := view_bytes(truncated) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_utf8
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn test_slice_bytes_boundary_and_oob() {
	mut euro := [u8(226), 130, 172]
	defer {
		unsafe {
			euro.free()
		}
	}
	tv := view_bytes(euro) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert tv.is_char_boundary(0)
	assert !tv.is_char_boundary(1)
	assert !tv.is_char_boundary(2)
	assert tv.is_char_boundary(3)
	assert !tv.is_char_boundary(-1)
	assert !tv.is_char_boundary(4)

	if _ := tv.slice_bytes(1, 3) {
		assert false
	} else {
		assert errors.code_of(err) == err_not_char_boundary
		assert errors.category_of(err) == .invalid_input
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	if _ := tv.slice_bytes(3, 1) {
		assert false
	} else {
		assert errors.code_of(err) == err_out_of_bounds
		assert errors.category_of(err) == .invalid_input
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	if _ := tv.slice_bytes(-1, 2) {
		assert false
	} else {
		assert errors.code_of(err) == err_out_of_bounds
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	if _ := tv.slice_bytes(0, 4) {
		assert false
	} else {
		assert errors.code_of(err) == err_out_of_bounds
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	sub := tv.slice_bytes(0, 3) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert sub.as_str() == '€'

	uninit := TextView{}
	assert !uninit.is_valid()
	if _ := uninit.slice_bytes(0, 0) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn test_textview_find() {
	hay := view('hello €🚀 world') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	needle := view('€🚀') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	empty := view('') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	missing := view('xyz') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert hay.find(needle) or { -1 } == 6
	assert hay.find(empty) or { -1 } == 0
	assert hay.find(missing) == none
}

fn test_graphemes_uax29_contract_and_rules() {
	// Contract case: "\r\n" (0:2), "e\u0301" (2:5), "👩\u200d🔬" (5:16), "🇺🇸" (16:24)
	tv := view('\r\ne\u0301👩\u200d🔬🇺🇸') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert tv.byte_len() == 24
	mut starts := []int{cap: 4}
	mut ends := []int{cap: 4}
	defer {
		unsafe {
			starts.free()
			ends.free()
		}
	}
	for g in tv.graphemes() {
		starts << g.start
		ends << g.end
		sub := g.slice_of(tv) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert sub.byte_len() == g.byte_len()
	}
	assert starts.len == 4
	assert starts[0] == 0 && ends[0] == 2
	assert starts[1] == 2 && ends[1] == 5
	assert starts[2] == 5 && ends[2] == 16
	assert starts[3] == 16 && ends[3] == 24

	// GB11 multi-ZWJ family emoji
	fam := view('👨\u200d👩\u200d👧') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut fam_count := 0
	for _ in fam.graphemes() {
		fam_count++
	}
	assert fam_count == 1

	// GB12/13 odd/even Regional_Indicator flags
	flags3 := view('🇺🇸🇺') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut f_count := 0
	for _ in flags3.graphemes() {
		f_count++
	}
	assert f_count == 2

	// GB6/7/8 Hangul jamo
	hangul := view('\u1100\u1161\u11A8') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut h_count := 0
	for _ in hangul.graphemes() {
		h_count++
	}
	assert h_count == 1

	// GB9c Devanagari Indic Conjunct Break: क + ् + ष
	dev := view('क\u094Dष') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut d_count := 0
	for _ in dev.graphemes() {
		d_count++
	}
	assert d_count == 1
}

fn test_normalize_golden_and_edge_cases() {
	lim := TextLimits{
		max_output_bytes:  4096
		max_combining_run: 32
	}

	// NFC / NFD golden: e + U+0301 -> c3a9 | 65cc81
	tv_e := view('e\u0301') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut nfc_e := normalize(tv_e, .nfc, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfc_e.destroy()
	}
	mut nfd_e := normalize(tv_e, .nfd, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfd_e.destroy()
	}
	mut exp_nfc_e := [u8(0xc3), 0xa9]
	mut exp_nfd_e := [u8(0x65), 0xcc, 0x81]
	defer {
		unsafe {
			exp_nfc_e.free()
			exp_nfd_e.free()
		}
	}
	assert bytes.equal_bytes(nfc_e.as_bytes(), exp_nfc_e)
	assert bytes.equal_bytes(nfd_e.as_bytes(), exp_nfd_e)

	// NFKC golden: U+FB01 (fi ligature) -> 6669 ("fi")
	tv_fi := view('\uFB01') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut nfkc_fi := normalize(tv_fi, .nfkc, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfkc_fi.destroy()
	}
	mut exp_nfkc_fi := [u8(0x66), 0x69]
	defer {
		unsafe {
			exp_nfkc_fi.free()
		}
	}
	assert bytes.equal_bytes(nfkc_fi.as_bytes(), exp_nfkc_fi)

	// Hangul algorithmic NFD (18B) + NFC roundtrip
	tv_han := view('가나다') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut nfd_han := normalize(tv_han, .nfd, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfd_han.destroy()
	}
	assert nfd_han.as_bytes().len == 18
	nfd_han_view := nfd_han.as_view() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut nfc_han := normalize(nfd_han_view, .nfc, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfc_han.destroy()
	}
	assert nfc_han.as_str() == '가나다'

	// Composition exclusions: U+0958 -> U+0915 + U+093C in both NFD and NFC
	tv_excl := view('\u0958') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut nfc_excl := normalize(tv_excl, .nfc, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfc_excl.destroy()
	}
	assert nfc_excl.as_str() == '\u0915\u093C'

	// Blocked composition: 'e' + U+030A (ccc=230) + U+0301 (ccc=230) stays uncomposed
	tv_blk := view('e\u030A\u0301') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut nfc_blk := normalize(tv_blk, .nfc, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfc_blk.destroy()
	}
	assert nfc_blk.as_str() == 'e\u030A\u0301'

	// Equal-CCC stability: U+0301 (230) + U+0300 (230) keeps order
	tv_eq := view('x\u0301\u0300') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut nfd_eq := normalize(tv_eq, .nfd, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfd_eq.destroy()
	}
	assert nfd_eq.as_str() == 'x\u0301\u0300'

	// Combining-run limit: 4 accepted, 5 rejected with 30410
	cap4 := TextLimits{
		max_output_bytes:  4096
		max_combining_run: 4
	}
	tv_4 := view('a\u0301\u0302\u0303\u0304') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut ok4 := normalize(tv_4, .nfd, cap4) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	ok4.destroy()
	ok4.destroy() // idempotent
	if _ := ok4.as_view() {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	tv_5 := view('a\u0301\u0302\u0303\u0304\u0305') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	if _ := normalize(tv_5, .nfd, cap4) {
		assert false
	} else {
		assert errors.code_of(err) == err_combining_run_exceeded
		assert errors.category_of(err) == .limit_exceeded
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	// Error atomicity of normalize_into
	mut dst := [u8(0xaa), 0xaa]
	defer {
		unsafe {
			dst.free()
		}
	}
	if _ := normalize_into(tv_e, .nfd, mut dst, lim) {
		assert false
	} else {
		assert errors.code_of(err) == err_buffer_too_small
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert dst[0] == 0xaa && dst[1] == 0xaa
}

fn test_locale_turkic_and_confusables() {
	tr := parse_locale('tr') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert tr.is_valid()
	tr_lang := tr.language()
	tr_tag := tr.tag()
	assert tr_lang == 'tr'
	assert tr_tag == 'tr'
	unsafe {
		tr_lang.free()
		tr_tag.free()
	}

	az := parse_locale('az-Latn-AZ') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	az_lang := az.language()
	assert az_lang == 'az'
	unsafe {
		az_lang.free()
	}

	en := parse_locale('en-US') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	en_lang := en.language()
	assert en_lang == 'en'
	unsafe {
		en_lang.free()
	}

	for bad_tag in ['', 'a', 'abcd', 'en-', '-en', 'en-12', 'en-US-extra'] {
		if _ := parse_locale(bad_tag) {
			assert false
		} else {
			assert errors.code_of(err) == err_invalid_locale
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
		}
	}

	upper_i := view('I') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	dotless_i := view('ı') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	dotted_upper_i := view('İ') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	lower_i := view('i') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}

	c1 := tr.compare(upper_i, dotless_i, .turkic_case_fold) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert c1 == 0
	c2 := tr.compare(dotted_upper_i, lower_i, .turkic_case_fold) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert c2 == 0
	c3 := tr.compare(upper_i, lower_i, .turkic_case_fold) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert c3 != 0

	if _ := en.compare(upper_i, lower_i, .turkic_case_fold) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	// Confusable non-equivalence: Latin 'a' vs Cyrillic 'а'
	lat_a := view('a') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	cyr_a := view('а') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	cmp_bin := en.compare(lat_a, cyr_a, .codepoint_binary) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert cmp_bin != 0
	cmp_tr := tr.compare(lat_a, cyr_a, .turkic_case_fold) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert cmp_tr != 0

	// Azeri (az-Latn-AZ) Turkic dotted/dotless I and zero-alloc is_language
	assert az.is_language('az')
	assert az.is_language('AZ')
	assert !az.is_language('tr')
	assert !az.is_language('a')
	az_c1 := az.compare(upper_i, dotless_i, .turkic_case_fold) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert az_c1 == 0
	az_c2 := az.compare(dotted_upper_i, lower_i, .turkic_case_fold) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert az_c2 == 0
	az_c3 := az.compare(upper_i, lower_i, .turkic_case_fold) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert az_c3 != 0
}

fn count_graphemes(s string) int {
	tv := view(s) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return -1
	}
	mut n := 0
	for _ in tv.graphemes() {
		n++
	}
	return n
}

fn test_ucd16_grapheme_regressions_and_decomp_bound() {
	// U+25AC ZWJ U+25AC -> 2 clusters (not Extended_Pictographic)
	assert count_graphemes('\u25AC\u200D\u25AC') == 2
	// U+1F1E6 ZWJ U+1F600 -> 2 clusters (RI is not Extended_Pictographic)
	assert count_graphemes('\U0001F1E6\u200D\U0001F600') == 2
	// U+0978 U+094D U+0915 -> 1 cluster (GB9c InCB=Consonant InCB=Linker InCB=Consonant)
	assert count_graphemes('\u0978\u094D\u0915') == 1
	// U+113D1 'a' -> 1 cluster (GB9b Prepend x)
	assert count_graphemes('\U000113D1a') == 1

	// Early decomposition bound on U+FDFA (18 codepoints) with max_output_bytes: 16 -> 30407
	fdfa := view('\uFDFA') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	small_lim := TextLimits{
		max_output_bytes:  16
		max_combining_run: 32
	}
	if mut bad := normalize(fdfa, .nfkd, small_lim) {
		bad.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn assert_norm_eq(input string, form NormalizationForm, expected string, lim TextLimits) {
	tv := view(input) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut out := normalize(tv, form, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		out.destroy()
	}
	assert out.as_str() == expected
}

fn assert_ucd16_norm_case(c1 string, c2 string, c3 string, c4 string, c5 string, lim TextLimits) {
	// NFC: c2 == toNFC(c1..c3) and c4 == toNFC(c4..c5)
	assert_norm_eq(c1, .nfc, c2, lim)
	assert_norm_eq(c2, .nfc, c2, lim)
	assert_norm_eq(c3, .nfc, c2, lim)
	assert_norm_eq(c4, .nfc, c4, lim)
	assert_norm_eq(c5, .nfc, c4, lim)
	// NFD: c3 == toNFD(c1..c3) and c5 == toNFD(c4..c5)
	assert_norm_eq(c1, .nfd, c3, lim)
	assert_norm_eq(c2, .nfd, c3, lim)
	assert_norm_eq(c3, .nfd, c3, lim)
	assert_norm_eq(c4, .nfd, c5, lim)
	assert_norm_eq(c5, .nfd, c5, lim)
	// NFKC: c4 == toNFKC(c1..c5)
	assert_norm_eq(c1, .nfkc, c4, lim)
	assert_norm_eq(c2, .nfkc, c4, lim)
	assert_norm_eq(c3, .nfkc, c4, lim)
	assert_norm_eq(c4, .nfkc, c4, lim)
	assert_norm_eq(c5, .nfkc, c4, lim)
	// NFKD: c5 == toNFKD(c1..c5)
	assert_norm_eq(c1, .nfkd, c5, lim)
	assert_norm_eq(c2, .nfkd, c5, lim)
	assert_norm_eq(c3, .nfkd, c5, lim)
	assert_norm_eq(c4, .nfkd, c5, lim)
	assert_norm_eq(c5, .nfkd, c5, lim)
}

fn test_ucd16_normalization_conformance_regressions() {
	lim := TextLimits{
		max_output_bytes:  4096
		max_combining_run: 64
	}

	// Pinned vectors from Unicode 16.0.0 NormalizationTest.txt (all 20 UAX #15 invariants per vector):
	// 1. Multi-CCC reordering & composition with combining marks: U+1E0A U+031B U+0323
	assert_ucd16_norm_case('\u1E0A\u031B\u0323', '\u1E0C\u031B\u0307', '\u0044\u031B\u0323\u0307',
		'\u1E0C\u031B\u0307', '\u0044\u031B\u0323\u0307', lim)

	// 2. Hebrew multi-CCC canonical reordering (Part0)
	assert_ucd16_norm_case('\u05B8\u05B9\u05B1\u0591\u05C3\u05B0\u05AC\u059F', '\u05B1\u05B8\u05B9\u0591\u05C3\u05B0\u05AC\u059F',
		'\u05B1\u05B8\u05B9\u0591\u05C3\u05B0\u05AC\u059F', '\u05B1\u05B8\u05B9\u0591\u05C3\u05B0\u05AC\u059F',
		'\u05B1\u05B8\u05B9\u0591\u05C3\u05B0\u05AC\u059F', lim)

	// 3. Hangul L + LV + T composition & decomposition: U+1100 U+AC00 U+11A8
	assert_ucd16_norm_case('\u1100\uAC00\u11A8', '\u1100\uAC01', '\u1100\u1100\u1161\u11A8',
		'\u1100\uAC01', '\u1100\u1100\u1161\u11A8', lim)

	// 4. Composition exclusions & singletons: U+0958, U+212B, U+2ADC
	assert_ucd16_norm_case('\u0958', '\u0915\u093C', '\u0915\u093C', '\u0915\u093C', '\u0915\u093C',
		lim)
	assert_ucd16_norm_case('\u212B', '\u00C5', '\u0041\u030A', '\u00C5', '\u0041\u030A',
		lim)
	assert_ucd16_norm_case('\u2ADC', '\u2ADD\u0338', '\u2ADD\u0338', '\u2ADD\u0338', '\u2ADD\u0338',
		lim)

	// 5. Non-starter decompositions: U+0344, U+0F73
	assert_ucd16_norm_case('\u0344', '\u0308\u0301', '\u0308\u0301', '\u0308\u0301', '\u0308\u0301',
		lim)
	assert_ucd16_norm_case('\u0F73', '\u0F71\u0F72', '\u0F71\u0F72', '\u0F71\u0F72', '\u0F71\u0F72',
		lim)

	// 6. Compatibility chains & non-BMP: U+FDFA, U+1D15E, U+01C4 U+0323
	fdfa_compat := '\u0635\u0644\u0649\u0020\u0627\u0644\u0644\u0647\u0020\u0639\u0644\u064A\u0647\u0020\u0648\u0633\u0644\u0645'
	assert_ucd16_norm_case('\uFDFA', '\uFDFA', '\uFDFA', fdfa_compat, fdfa_compat, lim)
	assert_ucd16_norm_case('\U0001D15E', '\U0001D157\U0001D165', '\U0001D157\U0001D165',
		'\U0001D157\U0001D165', '\U0001D157\U0001D165', lim)
	assert_ucd16_norm_case('\u01C4\u0323', '\u01C4\u0323', '\u01C4\u0323', '\u0044\u1E92\u030C',
		'\u0044\u005A\u0323\u030C', lim)

	// 7. UCD 16.0.0 Part 5 chained primary composites (Tulu-Tigalari)
	assert_ucd16_norm_case('\U0001138B\U000113C5\U000113C2', '\U0001138E\U000113C5',
		'\U0001138B\U000113C2\U000113C2\U000113C2', '\U0001138E\U000113C5', '\U0001138B\U000113C2\U000113C2\U000113C2',
		lim)

	// 8. Blocked composition: base + CCC 230 + CCC 230 stays uncomposed
	assert_norm_eq('\u0065\u030A\u0301', .nfc, '\u0065\u030A\u0301', lim)
}
