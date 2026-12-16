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
		errors.destroy_error(err)
		bad2 := TextLimits{
			max_output_bytes:  64
			max_combining_run: 0
		}
		bad2.validate() or {
			assert errors.code_of(err) == err_invalid_limits
			errors.destroy_error(err)
			good := TextLimits{
				max_output_bytes:  64
				max_combining_run: 8
			}
			good.validate() or {
				errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}

	if _ := view_bytes(overlong) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_utf8
		errors.destroy_error(err)
	}

	if _ := view_bytes(truncated) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_utf8
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}

	if _ := tv.slice_bytes(3, 1) {
		assert false
	} else {
		assert errors.code_of(err) == err_out_of_bounds
		assert errors.category_of(err) == .invalid_input
		errors.destroy_error(err)
	}

	if _ := tv.slice_bytes(-1, 2) {
		assert false
	} else {
		assert errors.code_of(err) == err_out_of_bounds
		errors.destroy_error(err)
	}

	if _ := tv.slice_bytes(0, 4) {
		assert false
	} else {
		assert errors.code_of(err) == err_out_of_bounds
		errors.destroy_error(err)
	}

	sub := tv.slice_bytes(0, 3) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}
}

fn test_textview_find() {
	hay := view('hello €🚀 world') or {
		errors.destroy_error(err)
		assert false
		return
	}
	needle := view('€🚀') or {
		errors.destroy_error(err)
		assert false
		return
	}
	empty := view('') or {
		errors.destroy_error(err)
		assert false
		return
	}
	missing := view('xyz') or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
			errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	mut nfc_e := normalize(tv_e, .nfc, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		nfc_e.destroy()
	}
	mut nfd_e := normalize(tv_e, .nfd, lim) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	mut nfkc_fi := normalize(tv_fi, .nfkc, lim) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	mut nfd_han := normalize(tv_han, .nfd, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		nfd_han.destroy()
	}
	assert nfd_han.as_bytes().len == 18
	nfd_han_view := nfd_han.as_view() or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut nfc_han := normalize(nfd_han_view, .nfc, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		nfc_han.destroy()
	}
	assert nfc_han.as_str() == '가나다'

	// Composition exclusions: U+0958 -> U+0915 + U+093C in both NFD and NFC
	tv_excl := view('\u0958') or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut nfc_excl := normalize(tv_excl, .nfc, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		nfc_excl.destroy()
	}
	assert nfc_excl.as_str() == '\u0915\u093C'

	// Blocked composition: 'e' + U+030A (ccc=230) + U+0301 (ccc=230) stays uncomposed
	tv_blk := view('e\u030A\u0301') or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut nfc_blk := normalize(tv_blk, .nfc, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		nfc_blk.destroy()
	}
	assert nfc_blk.as_str() == 'e\u030A\u0301'

	// Equal-CCC stability: U+0301 (230) + U+0300 (230) keeps order
	tv_eq := view('x\u0301\u0300') or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut nfd_eq := normalize(tv_eq, .nfd, lim) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	mut ok4 := normalize(tv_4, .nfd, cap4) or {
		errors.destroy_error(err)
		assert false
		return
	}
	ok4.destroy()
	ok4.destroy() // idempotent
	if _ := ok4.as_view() {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}

	tv_5 := view('a\u0301\u0302\u0303\u0304\u0305') or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := normalize(tv_5, .nfd, cap4) {
		assert false
	} else {
		assert errors.code_of(err) == err_combining_run_exceeded
		assert errors.category_of(err) == .limit_exceeded
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}
	assert dst[0] == 0xaa && dst[1] == 0xaa
}

fn test_locale_turkic_and_confusables() {
	tr := parse_locale('tr') or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	az_lang := az.language()
	assert az_lang == 'az'
	unsafe {
		az_lang.free()
	}

	en := parse_locale('en-US') or {
		errors.destroy_error(err)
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
			errors.destroy_error(err)
		}
	}

	upper_i := view('I') or {
		errors.destroy_error(err)
		assert false
		return
	}
	dotless_i := view('ı') or {
		errors.destroy_error(err)
		assert false
		return
	}
	dotted_upper_i := view('İ') or {
		errors.destroy_error(err)
		assert false
		return
	}
	lower_i := view('i') or {
		errors.destroy_error(err)
		assert false
		return
	}

	c1 := tr.compare(upper_i, dotless_i, .turkic_case_fold) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert c1 == 0
	c2 := tr.compare(dotted_upper_i, lower_i, .turkic_case_fold) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert c2 == 0
	c3 := tr.compare(upper_i, lower_i, .turkic_case_fold) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert c3 != 0

	if _ := en.compare(upper_i, lower_i, .turkic_case_fold) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}

	// Confusable non-equivalence: Latin 'a' vs Cyrillic 'а'
	lat_a := view('a') or {
		errors.destroy_error(err)
		assert false
		return
	}
	cyr_a := view('а') or {
		errors.destroy_error(err)
		assert false
		return
	}
	cmp_bin := en.compare(lat_a, cyr_a, .codepoint_binary) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert cmp_bin != 0
	cmp_tr := tr.compare(lat_a, cyr_a, .turkic_case_fold) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
		assert false
		return
	}
	assert az_c1 == 0
	az_c2 := az.compare(dotted_upper_i, lower_i, .turkic_case_fold) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert az_c2 == 0
	az_c3 := az.compare(upper_i, lower_i, .turkic_case_fold) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert az_c3 != 0
}

fn count_graphemes(s string) int {
	tv := view(s) or {
		errors.destroy_error(err)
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
		errors.destroy_error(err)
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
		errors.destroy_error(err)
	}
}

fn assert_norm_eq(input string, form NormalizationForm, expected string, lim TextLimits) {
	tv := view(input) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut out := normalize(tv, form, lim) or {
		errors.destroy_error(err)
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

fn hash_u32_be(mut h bytes.Sha256Hasher, mut scratch []u8, v u32) {
	scratch[0] = u8(v >> 24)
	scratch[1] = u8(v >> 16)
	scratch[2] = u8(v >> 8)
	scratch[3] = u8(v)
	h.update(scratch[..4])
}

fn hash_u64_be(mut h bytes.Sha256Hasher, mut scratch []u8, v u64) {
	scratch[0] = u8(v >> 56)
	scratch[1] = u8(v >> 48)
	scratch[2] = u8(v >> 40)
	scratch[3] = u8(v >> 32)
	scratch[4] = u8(v >> 24)
	scratch[5] = u8(v >> 16)
	scratch[6] = u8(v >> 8)
	scratch[7] = u8(v)
	h.update(scratch[..8])
}

fn hash_u32_table(mut h bytes.Sha256Hasher, mut scratch []u8, tag u8, ptr &u32, n int) {
	scratch[0] = tag
	scratch[1] = u8(u32(n) >> 24)
	scratch[2] = u8(u32(n) >> 16)
	scratch[3] = u8(u32(n) >> 8)
	scratch[4] = u8(u32(n))
	h.update(scratch[..5])
	for i := 0; i < n; i++ {
		hash_u32_be(mut h, mut scratch, unsafe { ptr[i] })
	}
}

fn hash_u64_table(mut h bytes.Sha256Hasher, mut scratch []u8, tag u8, ptr &u64, n int) {
	scratch[0] = tag
	scratch[1] = u8(u32(n) >> 24)
	scratch[2] = u8(u32(n) >> 16)
	scratch[3] = u8(u32(n) >> 8)
	scratch[4] = u8(u32(n))
	h.update(scratch[..5])
	for i := 0; i < n; i++ {
		hash_u64_be(mut h, mut scratch, unsafe { ptr[i] })
	}
}

const ucd_table_hash_domain = 'radoxv.codec.text.ucd.v1\x00'

fn compute_profile_table_hash(p UnicodeProfile) ![32]u8 {
	ver := p.version()!
	mut h := bytes.new_sha256()
	mut scratch := []u8{len: 8}
	defer {
		unsafe { scratch.free() }
	}
	h.update(unsafe { ucd_table_hash_domain.str.vbytes(ucd_table_hash_domain.len) })
	hash_u32_be(mut h, mut scratch, u32(ver.len))
	h.update(unsafe { ver.str.vbytes(ver.len) })
	scratch[0] = if p == .u18_0 { u8(2) } else { u8(1) }
	h.update(scratch[..1])

	hash_u32_table(mut h, mut scratch, 1, unsafe { &u32(&ucd_ccc_table[0]) }, ucd_ccc_table.len)
	hash_u32_table(mut h, mut scratch, 2, unsafe { &u32(&ucd_canon_keys[0]) }, ucd_canon_keys.len)
	hash_u32_table(mut h, mut scratch, 3, unsafe { &u32(&ucd_canon_meta[0]) }, ucd_canon_meta.len)
	hash_u32_table(mut h, mut scratch, 4, unsafe { &u32(&ucd_canon_pool[0]) }, ucd_canon_pool.len)
	hash_u32_table(mut h, mut scratch, 5, unsafe { &u32(&ucd_compat_keys[0]) }, ucd_compat_keys.len)
	hash_u32_table(mut h, mut scratch, 6, unsafe { &u32(&ucd_compat_meta[0]) }, ucd_compat_meta.len)
	hash_u32_table(mut h, mut scratch, 7, unsafe { &u32(&ucd_compat_pool[0]) }, ucd_compat_pool.len)
	hash_u64_table(mut h, mut scratch, 8, unsafe { &u64(&ucd_comp_keys[0]) }, ucd_comp_keys.len)
	hash_u32_table(mut h, mut scratch, 9, unsafe { &u32(&ucd_comp_vals[0]) }, ucd_comp_vals.len)
	hash_u64_table(mut h, mut scratch, 10, unsafe { &u64(&ucd_extend_ranges[0]) }, ucd_extend_ranges.len)
	hash_u64_table(mut h, mut scratch, 11, unsafe { &u64(&ucd_spacing_ranges[0]) }, ucd_spacing_ranges.len)
	hash_u64_table(mut h, mut scratch, 12, unsafe { &u64(&ucd_control_ranges[0]) }, ucd_control_ranges.len)
	hash_u64_table(mut h, mut scratch, 13, unsafe { &u64(&ucd_prepend_ranges[0]) }, ucd_prepend_ranges.len)
	hash_u64_table(mut h, mut scratch, 14, unsafe { &u64(&ucd_ext_picto_ranges[0]) },
		ucd_ext_picto_ranges.len)
	hash_u64_table(mut h, mut scratch, 15, unsafe { &u64(&ucd_incb_cons_ranges[0]) },
		ucd_incb_cons_ranges.len)
	hash_u64_table(mut h, mut scratch, 16, unsafe { &u64(&ucd_incb_linker_ranges[0]) },
		ucd_incb_linker_ranges.len)
	hash_u64_table(mut h, mut scratch, 17, unsafe { &u64(&ucd_incb_extend_ranges[0]) },
		ucd_incb_extend_ranges.len)
	hash_u64_table(mut h, mut scratch, 18, unsafe { &u64(&ucd_hangul_l_ranges[0]) },
		ucd_hangul_l_ranges.len)
	hash_u64_table(mut h, mut scratch, 19, unsafe { &u64(&ucd_hangul_v_ranges[0]) },
		ucd_hangul_v_ranges.len)
	hash_u64_table(mut h, mut scratch, 20, unsafe { &u64(&ucd_hangul_t_ranges[0]) },
		ucd_hangul_t_ranges.len)
	hash_u64_table(mut h, mut scratch, 21, unsafe { &u64(&ucd_nfd_qc_not_yes_ranges[0]) },
		ucd_nfd_qc_not_yes_ranges.len)
	hash_u64_table(mut h, mut scratch, 22, unsafe { &u64(&ucd_nfc_qc_not_yes_ranges[0]) },
		ucd_nfc_qc_not_yes_ranges.len)
	hash_u64_table(mut h, mut scratch, 23, unsafe { &u64(&ucd_nfkd_qc_not_yes_ranges[0]) },
		ucd_nfkd_qc_not_yes_ranges.len)
	hash_u64_table(mut h, mut scratch, 24, unsafe { &u64(&ucd_nfkc_qc_not_yes_ranges[0]) },
		ucd_nfkc_qc_not_yes_ranges.len)
	hash_u64_table(mut h, mut scratch, 25, unsafe { &u64(&ucd_mark_ranges[0]) }, ucd_mark_ranges.len)

	if p == .u18_0 {
		hash_u32_table(mut h, mut scratch, 101, unsafe { &u32(&ucd_u18_ccc_overrides[0]) },
			ucd_u18_ccc_overrides.len)
		hash_u32_table(mut h, mut scratch, 102, unsafe { &u32(&ucd_u18_compat_keys[0]) },
			ucd_u18_compat_keys.len)
		hash_u32_table(mut h, mut scratch, 103, unsafe { &u32(&ucd_u18_compat_meta[0]) },
			ucd_u18_compat_meta.len)
		hash_u32_table(mut h, mut scratch, 104, unsafe { &u32(&ucd_u18_compat_pool[0]) },
			ucd_u18_compat_pool.len)
		hash_u64_table(mut h, mut scratch, 105, unsafe { &u64(&ucd_u18_extend_overrides[0]) },
			ucd_u18_extend_overrides.len)
		hash_u64_table(mut h, mut scratch, 106, unsafe { &u64(&ucd_u18_spacing_overrides[0]) },
			ucd_u18_spacing_overrides.len)
		hash_u64_table(mut h, mut scratch, 107, unsafe { &u64(&ucd_u18_prepend_overrides[0]) },
			ucd_u18_prepend_overrides.len)
		hash_u64_table(mut h, mut scratch, 108, unsafe { &u64(&ucd_u18_ext_picto_overrides[0]) },
			ucd_u18_ext_picto_overrides.len)
		hash_u64_table(mut h, mut scratch, 109, unsafe { &u64(&ucd_u18_incb_cons_overrides[0]) },
			ucd_u18_incb_cons_overrides.len)
		hash_u64_table(mut h, mut scratch, 110, unsafe { &u64(&ucd_u18_incb_linker_overrides[0]) },
			ucd_u18_incb_linker_overrides.len)
		hash_u64_table(mut h, mut scratch, 111, unsafe { &u64(&ucd_u18_incb_extend_overrides[0]) },
			ucd_u18_incb_extend_overrides.len)
		hash_u64_table(mut h, mut scratch, 112, unsafe { &u64(&ucd_u18_nfkd_qc_not_yes_overrides[0]) },
			ucd_u18_nfkd_qc_not_yes_overrides.len)
		hash_u64_table(mut h, mut scratch, 113, unsafe { &u64(&ucd_u18_nfkc_qc_not_yes_overrides[0]) },
			ucd_u18_nfkc_qc_not_yes_overrides.len)
		hash_u64_table(mut h, mut scratch, 114, unsafe { &u64(&ucd_u18_mark_overrides[0]) },
			ucd_u18_mark_overrides.len)
	}
	return h.finalize()
}

fn check_sorted_non_overlapping_overrides(ptr &u64, n int) {
	assert n > 0
	mut prev_end := u32(0)
	for i := 0; i < n; i++ {
		v := unsafe { ptr[i] }
		s := u32(v >> 22)
		e := u32((v >> 1) & 0x1fffff)
		assert s <= e
		assert e <= 0x10ffff
		if i > 0 {
			assert prev_end < s
		}
		prev_end = e
	}
}

fn check_sorted_u32_keys(ptr &u32, n int, shift u32) {
	assert n > 0
	mut prev := u32(0)
	for i := 0; i < n; i++ {
		k := unsafe { ptr[i] } >> shift
		assert k <= 0x10ffff
		if i > 0 {
			assert prev < k
		}
		prev = k
	}
}

fn count_graphemes_profile(s string, profile UnicodeProfile) int {
	tv := view(s) or {
		errors.destroy_error(err)
		assert false
		return -1
	}
	mut it := tv.graphemes_with_profile(profile) or {
		errors.destroy_error(err)
		assert false
		return -1
	}
	mut n := 0
	for _ in it {
		n++
	}
	return n
}

fn check_is_mark(p UnicodeProfile, cp u32, expected bool) {
	got := p.is_combining_mark(cp) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert got == expected
}

fn test_unicode_profiles_and_table_hashes() {
	// .unset fails closed on every profile-aware entrypoint
	unset := UnicodeProfile.unset
	if _ := unset.validate() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	if _ := unset.version() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	if _ := unset.table_hash() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	if _ := unset.table_hash_hex() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	if _ := unset.combining_class(0x0301) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	if _ := unset.is_combining_mark(0x0301) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}

	tv := view('abc') or {
		errors.destroy_error(err)
		assert false
		return
	}
	lim := TextLimits{
		max_output_bytes:  64
		max_combining_run: 8
	}
	if mut o := normalize_with_profile(tv, .nfc, .unset, lim) {
		o.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	mut dst := [u8(0xcc), 0xcc, 0xcc, 0xcc]
	defer {
		unsafe { dst.free() }
	}
	if _ := normalize_into_with_profile(tv, .nfc, .unset, mut dst, lim) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	assert dst[0] == 0xcc && dst[1] == 0xcc && dst[2] == 0xcc && dst[3] == 0xcc

	if _ := tv.graphemes_with_profile(.unset) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	uninit := TextView{}
	if _ := uninit.graphemes_with_profile(.u16_0) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}

	// Versions and live vs pinned SHA-256 table hashes
	v16 := UnicodeProfile.u16_0.version() or {
		errors.destroy_error(err)
		assert false
		return
	}
	v18 := UnicodeProfile.u18_0.version() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert v16 == '16.0.0'
	assert v18 == '18.0.0'
	assert unicode_version == '16.0.0'

	h16 := UnicodeProfile.u16_0.table_hash() or {
		errors.destroy_error(err)
		assert false
		return
	}
	h18 := UnicodeProfile.u18_0.table_hash() or {
		errors.destroy_error(err)
		assert false
		return
	}
	live16 := compute_profile_table_hash(.u16_0) or {
		errors.destroy_error(err)
		assert false
		return
	}
	live18 := compute_profile_table_hash(.u18_0) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert h16 == live16
	assert h18 == live18
	assert h16 != h18

	hex16 := UnicodeProfile.u16_0.table_hash_hex() or {
		errors.destroy_error(err)
		assert false
		return
	}
	hex18 := UnicodeProfile.u18_0.table_hash_hex() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert hex16.len == 64
	assert hex18.len == 64
	assert hex16 != hex18
	hex_digits := '0123456789abcdef'
	for i := 0; i < 32; i++ {
		assert hex16[i * 2] == hex_digits[h16[i] >> 4]
		assert hex16[i * 2 + 1] == hex_digits[h16[i] & 0x0f]
		assert hex18[i * 2] == hex_digits[h18[i] >> 4]
		assert hex18[i * 2 + 1] == hex_digits[h18[i] & 0x0f]
	}

	// Profile-aware CCC and General_Category=M queries
	c16 := UnicodeProfile.u16_0.combining_class(0x05c8) or {
		errors.destroy_error(err)
		assert false
		return
	}
	c18 := UnicodeProfile.u18_0.combining_class(0x05c8) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert c16 == 0
	assert c18 == 10
	c_oob := UnicodeProfile.u18_0.combining_class(0x110000) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert c_oob == 0
	c_sur := UnicodeProfile.u18_0.combining_class(0xd800) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert c_sur == 0
	check_is_mark(.u16_0, 0x0301, true)
	check_is_mark(.u18_0, 0x0301, true)
	check_is_mark(.u16_0, 0x05c8, false)
	check_is_mark(.u18_0, 0x05c8, true)
	check_is_mark(.u18_0, 0x0061, false)
	check_is_mark(.u18_0, 0x110000, false)
}

fn test_u18_override_table_invariants() {
	check_sorted_u32_keys(unsafe { &u32(&ucd_u18_ccc_overrides[0]) }, ucd_u18_ccc_overrides.len,
		8)
	check_sorted_u32_keys(unsafe { &u32(&ucd_u18_compat_keys[0]) }, ucd_u18_compat_keys.len,
		0)
	assert ucd_u18_compat_keys.len == ucd_u18_compat_meta.len

	check_sorted_non_overlapping_overrides(unsafe { &u64(&ucd_u18_extend_overrides[0]) },
		ucd_u18_extend_overrides.len)
	check_sorted_non_overlapping_overrides(unsafe { &u64(&ucd_u18_spacing_overrides[0]) },
		ucd_u18_spacing_overrides.len)
	check_sorted_non_overlapping_overrides(unsafe { &u64(&ucd_u18_prepend_overrides[0]) },
		ucd_u18_prepend_overrides.len)
	check_sorted_non_overlapping_overrides(unsafe { &u64(&ucd_u18_ext_picto_overrides[0]) },
		ucd_u18_ext_picto_overrides.len)
	check_sorted_non_overlapping_overrides(unsafe { &u64(&ucd_u18_incb_cons_overrides[0]) },
		ucd_u18_incb_cons_overrides.len)
	check_sorted_non_overlapping_overrides(unsafe { &u64(&ucd_u18_incb_linker_overrides[0]) },
		ucd_u18_incb_linker_overrides.len)
	check_sorted_non_overlapping_overrides(unsafe { &u64(&ucd_u18_incb_extend_overrides[0]) },
		ucd_u18_incb_extend_overrides.len)
	check_sorted_non_overlapping_overrides(unsafe { &u64(&ucd_u18_nfkd_qc_not_yes_overrides[0]) },
		ucd_u18_nfkd_qc_not_yes_overrides.len)
	check_sorted_non_overlapping_overrides(unsafe { &u64(&ucd_u18_nfkc_qc_not_yes_overrides[0]) },
		ucd_u18_nfkc_qc_not_yes_overrides.len)
	check_sorted_non_overlapping_overrides(unsafe { &u64(&ucd_u18_mark_overrides[0]) },
		ucd_u18_mark_overrides.len)

	// Explicit negative entries present and effective
	assert ucd_lookup_range_override(unsafe { &u64(&ucd_u18_prepend_overrides[0]) }, ucd_u18_prepend_overrides.len,
		0x11a3a) == -1
	assert ucd_range_for(unsafe { &u64(&ucd_prepend_ranges[0]) }, ucd_prepend_ranges.len,
		unsafe { &u64(&ucd_u18_prepend_overrides[0]) }, ucd_u18_prepend_overrides.len, 0x11a3a,
		.u16_0)
	assert !ucd_range_for(unsafe { &u64(&ucd_prepend_ranges[0]) }, ucd_prepend_ranges.len,
		unsafe { &u64(&ucd_u18_prepend_overrides[0]) }, ucd_u18_prepend_overrides.len, 0x11a3a,
		.u18_0)

	assert ucd_lookup_range_override(unsafe { &u64(&ucd_u18_ext_picto_overrides[0]) },
		ucd_u18_ext_picto_overrides.len, 0x2605) == -1
	assert ucd_range_for(unsafe { &u64(&ucd_ext_picto_ranges[0]) }, ucd_ext_picto_ranges.len,
		unsafe { &u64(&ucd_u18_ext_picto_overrides[0]) }, ucd_u18_ext_picto_overrides.len, 0x2605,
		.u16_0)
	assert !ucd_range_for(unsafe { &u64(&ucd_ext_picto_ranges[0]) }, ucd_ext_picto_ranges.len,
		unsafe { &u64(&ucd_u18_ext_picto_overrides[0]) }, ucd_u18_ext_picto_overrides.len, 0x2605,
		.u18_0)

	assert ucd_lookup_range_override(unsafe { &u64(&ucd_u18_incb_extend_overrides[0]) },
		ucd_u18_incb_extend_overrides.len, 0x1039) == -1
	assert ucd_range_for(unsafe { &u64(&ucd_incb_extend_ranges[0]) }, ucd_incb_extend_ranges.len,
		unsafe { &u64(&ucd_u18_incb_extend_overrides[0]) }, ucd_u18_incb_extend_overrides.len,
		0x1039, .u16_0)
	assert !ucd_range_for(unsafe { &u64(&ucd_incb_extend_ranges[0]) }, ucd_incb_extend_ranges.len,
		unsafe { &u64(&ucd_u18_incb_extend_overrides[0]) }, ucd_u18_incb_extend_overrides.len,
		0x1039, .u18_0)
	assert !ucd_range_for(unsafe { &u64(&ucd_incb_linker_ranges[0]) }, ucd_incb_linker_ranges.len,
		unsafe { &u64(&ucd_u18_incb_linker_overrides[0]) }, ucd_u18_incb_linker_overrides.len,
		0x1039, .u16_0)
	assert ucd_range_for(unsafe { &u64(&ucd_incb_linker_ranges[0]) }, ucd_incb_linker_ranges.len,
		unsafe { &u64(&ucd_u18_incb_linker_overrides[0]) }, ucd_u18_incb_linker_overrides.len,
		0x1039, .u18_0)
}

fn assert_norm_profile_eq(input string, form NormalizationForm, profile UnicodeProfile, expected string, lim TextLimits) {
	tv := view(input) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut out := normalize_with_profile(tv, form, profile, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		out.destroy()
	}
	assert out.as_str() == expected
}

fn test_u18_normalization_and_grapheme_overrides() {
	lim := TextLimits{
		max_output_bytes:  4096
		max_combining_run: 32
	}
	// U+209D: unchanged in U16 NFKC/NFKD, decomposes to 'w' in U18
	assert_norm_profile_eq('\u209D', .nfkc, .u16_0, '\u209D', lim)
	assert_norm_profile_eq('\u209D', .nfkc, .u18_0, 'w', lim)
	assert_norm_profile_eq('\u209D', .nfkd, .u16_0, '\u209D', lim)
	assert_norm_profile_eq('\u209D', .nfkd, .u18_0, 'w', lim)

	// Recursive U18 compat decomposition: U+1D6A6 -> U+1DF95 -> U+00DF ('ß')
	assert_norm_profile_eq('\U0001D6A6', .nfkc, .u16_0, '\U0001D6A6', lim)
	assert_norm_profile_eq('\U0001D6A6', .nfkc, .u18_0, '\u00DF', lim)
	assert_norm_profile_eq('\U0001D6A6', .nfkd, .u18_0, '\u00DF', lim)

	// U18 CCC override: U+05C9 (CCC=21) + U+05C8 (CCC=10) reorders only under .u18_0
	assert_norm_profile_eq('\u05C9\u05C8', .nfc, .u16_0, '\u05C9\u05C8', lim)
	assert_norm_profile_eq('\u05C9\u05C8', .nfc, .u18_0, '\u05C8\u05C9', lim)
	assert_norm_profile_eq('\u05C9\u05C8', .nfd, .u16_0, '\u05C9\u05C8', lim)
	assert_norm_profile_eq('\u05C9\u05C8', .nfd, .u18_0, '\u05C8\u05C9', lim)

	// U18 grapheme negative & positive overrides + UAX #29 18.0.0 GB9c
	// 1. U+2605 ZWJ U+2605: removed from Extended_Pictographic in U18
	assert count_graphemes_profile('\u2605\u200D\u2605', .u16_0) == 1
	assert count_graphemes_profile('\u2605\u200D\u2605', .u18_0) == 2
	// 2. U+11A3A 'a': removed from Prepend in U18
	assert count_graphemes_profile('\U00011A3Aa', .u16_0) == 1
	assert count_graphemes_profile('\U00011A3Aa', .u18_0) == 2
	// 3. Myanmar Consonant + Virama (moved from InCB=Extend to InCB=Linker in U18) + Consonant
	assert count_graphemes_profile('\u1000\u1039\u1000', .u16_0) == 2
	assert count_graphemes_profile('\u1000\u1039\u1000', .u18_0) == 1
	// 4. U18 GB9c Linker x Consonant without leading Consonant
	assert count_graphemes_profile('\u094D\u0915', .u16_0) == 2
	assert count_graphemes_profile('\u094D\u0915', .u18_0) == 1
	// 5. U18 GB9c Vedic Linker + InCB=Extend + Consonant
	assert count_graphemes_profile('\u1CF5\u0308\u0915', .u16_0) == 2
	assert count_graphemes_profile('\u1CF5\u0308\u0915', .u18_0) == 1
	// 6. Balinese conjunct (U18 InCB expansion)
	assert count_graphemes_profile('\u1B05\u1B44\u1B33\u1B03', .u16_0) == 2
	assert count_graphemes_profile('\u1B05\u1B44\u1B33\u1B03', .u18_0) == 1
}

fn test_fast_path_ascii_quick_check_and_limits() {
	lim := TextLimits{
		max_output_bytes:  4096
		max_combining_run: 32
	}
	// Pure ASCII fast path (empty + non-empty + overlap/aliasing dst)
	tv_empty := view('') or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut o_empty := normalize_with_profile(tv_empty, .nfc, .u18_0, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert o_empty.as_bytes().len == 0
	o_empty.destroy()

	mut alias_buf := [u8(`h`), `e`, `l`, `l`, `o`, `!`]
	defer {
		unsafe { alias_buf.free() }
	}
	tv_alias := view_bytes(alias_buf) or {
		errors.destroy_error(err)
		assert false
		return
	}
	n_alias := normalize_into_with_profile(tv_alias, .nfkc, .u18_0, mut alias_buf, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert n_alias == 6
	assert alias_buf[0] == `h` && alias_buf[5] == `!`

	// ASCII max_output_bytes rejection (30407) & dst too small (30408), error-atomic
	tiny_lim := TextLimits{
		max_output_bytes:  4
		max_combining_run: 4
	}
	mut sentinel := [u8(0xee), 0xee, 0xee]
	defer {
		unsafe { sentinel.free() }
	}
	if _ := normalize_into_with_profile(tv_alias, .nfc, .u16_0, mut sentinel, tiny_lim) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}
	assert sentinel[0] == 0xee && sentinel[1] == 0xee && sentinel[2] == 0xee

	if _ := normalize_into_with_profile(tv_alias, .nfc, .u16_0, mut sentinel, lim) {
		assert false
	} else {
		assert errors.code_of(err) == err_buffer_too_small
		errors.destroy_error(err)
	}
	assert sentinel[0] == 0xee && sentinel[1] == 0xee && sentinel[2] == 0xee

	// Quick_Check == Yes fast-path predicate checks
	tv_latin := view('Café résumé') or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert quick_check_can_bypass(tv_latin, .nfc, .u16_0, lim)
	assert !quick_check_can_bypass(tv_latin, .nfd, .u16_0, lim)

	tv_maybe := view('e\u0301') or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert !quick_check_can_bypass(tv_maybe, .nfc, .u16_0, lim)
	assert quick_check_can_bypass(tv_maybe, .nfd, .u16_0, lim)

	// Out-of-order CCC must NOT bypass even when all CPs have NFD_QC == Yes
	tv_unordered := view('a\u0301\u0323') or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert !quick_check_can_bypass(tv_unordered, .nfd, .u16_0, lim)

	// Profile-sensitive Quick_Check: U+209D is NFKC_QC==Yes in U16, No in U18
	tv_209d := view('\u209D') or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert quick_check_can_bypass(tv_209d, .nfkc, .u16_0, lim)
	assert !quick_check_can_bypass(tv_209d, .nfkc, .u18_0, lim)

	// Tight limits parity: U+1FA7 (NFC_QC==Yes, 3B UTF-8, canonically decomposes to 4 CPs / 3 marks)
	tv_1fa7 := view('\u1FA7') or {
		errors.destroy_error(err)
		assert false
		return
	}
	lim_run2 := TextLimits{
		max_output_bytes:  64
		max_combining_run: 2
	}
	assert !quick_check_can_bypass(tv_1fa7, .nfc, .u16_0, lim_run2)
	if mut bad := normalize_with_profile(tv_1fa7, .nfc, .u16_0, lim_run2) {
		bad.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_combining_run_exceeded
		errors.destroy_error(err)
	}
	lim_bytes3 := TextLimits{
		max_output_bytes:  3
		max_combining_run: 32
	}
	assert !quick_check_can_bypass(tv_1fa7, .nfc, .u16_0, lim_bytes3)
	if mut bad := normalize_with_profile(tv_1fa7, .nfc, .u16_0, lim_bytes3) {
		bad.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// Input length > max_output_bytes but normalized NFC output fits (3B 'e\u0301' -> 2B '\u00e9')
	lim_bytes2 := TextLimits{
		max_output_bytes:  2
		max_combining_run: 4
	}
	mut ok2 := normalize_with_profile(tv_maybe, .nfc, .u16_0, lim_bytes2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert ok2.as_str() == '\u00e9'
	ok2.destroy()

	// Monotonic combining-run > max_combining_run must still return 30410 (not 30407)
	tv_5marks := view('a\u0316\u0317\u0318\u0319\u031A') or {
		errors.destroy_error(err)
		assert false
		return
	}
	lim_prec := TextLimits{
		max_output_bytes:  8
		max_combining_run: 4
	}
	if mut bad := normalize_with_profile(tv_5marks, .nfd, .u16_0, lim_prec) {
		bad.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_combining_run_exceeded
		errors.destroy_error(err)
	}
}

fn concurrent_text_worker(tid int) int {
	lim := TextLimits{
		max_output_bytes:  256
		max_combining_run: 32
	}
	profile := if (tid & 1) == 0 { UnicodeProfile.u16_0 } else { UnicodeProfile.u18_0 }
	tv_ascii := view('The quick brown fox 0123456789') or {
		errors.destroy_error(err)
		return 1
	}
	tv_mix := view('Café \u209D \u05C9\u05C8 \u1000\u1039\u1000 \u2605\u200D\u2605') or {
		errors.destroy_error(err)
		return 2
	}
	mut dst := []u8{len: 256}
	defer {
		unsafe { dst.free() }
	}
	for _ in 0 .. 200 {
		h := profile.table_hash() or {
			errors.destroy_error(err)
			return 3
		}
		if h[0] == 0 && h[1] == 0 {
			return 4
		}
		n1 := normalize_into_with_profile(tv_ascii, .nfc, profile, mut dst, lim) or {
			errors.destroy_error(err)
			return 5
		}
		if n1 != tv_ascii.byte_len() {
			return 6
		}
		mut o := normalize_with_profile(tv_mix, .nfkc, profile, lim) or {
			errors.destroy_error(err)
			return 7
		}
		o.destroy()
		mut git := tv_mix.graphemes_with_profile(profile) or {
			errors.destroy_error(err)
			return 8
		}
		mut gc := 0
		for _ in git {
			gc++
		}
		if gc <= 0 {
			return 9
		}
		ccc := profile.combining_class(0x05c8) or {
			errors.destroy_error(err)
			return 10
		}
		if (profile == .u16_0 && ccc != 0) || (profile == .u18_0 && ccc != 10) {
			return 11
		}
	}
	return 0
}

fn test_concurrent_profile_reads_tsan() {
	mut threads := []thread int{cap: 4}
	defer {
		unsafe { threads.free() }
	}
	for i := 0; i < 4; i++ {
		threads << spawn concurrent_text_worker(i)
	}
	for t in threads {
		rc := t.wait()
		assert rc == 0
	}
}
