module text

import base.errors
import kernels.bytes

struct SplitMix64 {
mut:
	state u64
}

fn (mut rng SplitMix64) next_u64() u64 {
	rng.state += u64(0x9e3779b97f4a7c15)
	mut z := rng.state
	z = (z ^ (z >> 30)) * u64(0xbf58476d1ce4e5b9)
	z = (z ^ (z >> 27)) * u64(0x94d049bb133111eb)
	return z ^ (z >> 31)
}

fn (mut rng SplitMix64) next_int(bound int) int {
	return int(rng.next_u64() % u64(bound))
}

fn build_seeded_utf8(mut rng SplitMix64, pieces int) []u8 {
	// Mix of ASCII, Hangul, Latin precomposed/combining, Devanagari, ZWJ emoji, RI flags
	corpus := [
		'a',
		'I',
		'i',
		'ı',
		'İ',
		'e\u0301',
		'\u00e9',
		'\u0301',
		'\u0300',
		'\u0316',
		'가',
		'\u1100\u1161\u11a8',
		'क\u094dष',
		'👩\u200d🔬',
		'🇺🇸',
		'\r\n',
		'\uFB01',
		'\u0958',
		'\u209D',
		'\U0001D6A6',
		'\u05C9\u05C8',
		'\u1000\u1039\u1000',
		'\u2605\u200D\u2605',
		'\U00011A3Aa',
	]
	defer {
		unsafe {
			(&array(&corpus)).free()
		}
	}
	mut total := 0
	mut picks := []int{len: pieces}
	defer {
		unsafe {
			picks.free()
		}
	}
	for i := 0; i < pieces; i++ {
		idx := rng.next_int(corpus.len)
		picks[i] = idx
		total += corpus[idx].len
	}
	mut out := []u8{len: total}
	mut pos := 0
	for i := 0; i < pieces; i++ {
		s := corpus[picks[i]]
		for j := 0; j < s.len; j++ {
			out[pos] = s[j]
			pos++
		}
	}
	return out
}

fn check_boundary_conservation(raw []u8) {
	tv := view_bytes(raw) or {
		errors.destroy_error(err)
		assert false
		return
	}

	// Codepoint byte conservation + mid-codepoint rejection
	mut cp_bytes := 0
	mut prev_end := 0
	for sp in tv.codepoints() {
		assert sp.start == prev_end
		assert sp.end > sp.start
		cp_bytes += sp.end - sp.start
		prev_end = sp.end
		for j := sp.start + 1; j < sp.end; j++ {
			assert !tv.is_char_boundary(j)
			if _ := tv.slice_bytes(j, sp.end) {
				assert false
			} else {
				assert errors.code_of(err) == err_not_char_boundary
				errors.destroy_error(err)
			}
		}
	}
	assert cp_bytes == tv.byte_len()

	// Grapheme byte conservation across both frozen U16 and U18 profiles
	mut profiles := [UnicodeProfile.u16_0, .u18_0]
	defer {
		unsafe { profiles.free() }
	}
	for p in profiles {
		mut gr_bytes := 0
		mut g_prev := 0
		mut git := tv.graphemes_with_profile(p) or {
			errors.destroy_error(err)
			assert false
			return
		}
		for g in git {
			assert g.start == g_prev
			assert g.end > g.start
			gr_bytes += g.byte_len()
			g_prev = g.end
		}
		assert gr_bytes == tv.byte_len()
	}
}

fn test_law_utf8_boundary_conservation_and_mid_codepoint_rejection() {
	mut rng := SplitMix64{
		state: u64(0x20261210c0dec001)
	}
	for _ in 0 .. 100 {
		mut raw := build_seeded_utf8(mut rng, 12)
		check_boundary_conservation(raw)
		unsafe {
			raw.free()
		}
	}
}

fn check_normalization_laws(raw []u8, lim TextLimits) {
	tv := view_bytes(raw) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut forms := [NormalizationForm.nfc, .nfd, .nfkc, .nfkd]
	mut profiles := [UnicodeProfile.u16_0, .u18_0]
	defer {
		unsafe {
			forms.free()
			profiles.free()
		}
	}
	for p in profiles {
		for f in forms {
			mut once := normalize_with_profile(tv, f, p, lim) or {
				errors.destroy_error(err)
				assert false
				return
			}
			once_tv := once.as_view() or {
				once.destroy()
				errors.destroy_error(err)
				assert false
				return
			}
			mut twice := normalize_with_profile(once_tv, f, p, lim) or {
				once.destroy()
				errors.destroy_error(err)
				assert false
				return
			}
			assert bytes.equal_bytes(once.as_bytes(), twice.as_bytes())
			// Legacy normalize() must remain bit-identical to .u16_0
			if p == .u16_0 {
				mut legacy := normalize(tv, f, lim) or {
					twice.destroy()
					once.destroy()
					errors.destroy_error(err)
					assert false
					return
				}
				assert bytes.equal_bytes(once.as_bytes(), legacy.as_bytes())
				legacy.destroy()
			}
			twice.destroy()
			once.destroy()
		}

		// Canonical equivalence: NFD(NFC(x, p), p) == NFD(x, p)
		mut nfc1 := normalize_with_profile(tv, .nfc, p, lim) or {
			errors.destroy_error(err)
			assert false
			return
		}
		nfc1_tv := nfc1.as_view() or {
			nfc1.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		mut nfd_of_nfc := normalize_with_profile(nfc1_tv, .nfd, p, lim) or {
			nfc1.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		mut nfd1 := normalize_with_profile(tv, .nfd, p, lim) or {
			nfd_of_nfc.destroy()
			nfc1.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		assert bytes.equal_bytes(nfd_of_nfc.as_bytes(), nfd1.as_bytes())
		nfd1.destroy()
		nfd_of_nfc.destroy()
		nfc1.destroy()
	}
}

fn test_law_uax15_normalization_idempotence_and_equivalence() {
	mut rng := SplitMix64{
		state: u64(0x20261210c0dec002)
	}
	lim := TextLimits{
		max_output_bytes:  8192
		max_combining_run: 128
	}
	for _ in 0 .. 80 {
		mut raw := build_seeded_utf8(mut rng, 10)
		check_normalization_laws(raw, lim)
		unsafe {
			raw.free()
		}
	}
}

fn check_locale_triplet(tr Locale, ra []u8, rb []u8, rc []u8) {
	va := view_bytes(ra) or {
		errors.destroy_error(err)
		assert false
		return
	}
	vb := view_bytes(rb) or {
		errors.destroy_error(err)
		assert false
		return
	}
	vc := view_bytes(rc) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut modes := [CollationMode.codepoint_binary, .ascii_case_fold, .turkic_case_fold]
	defer {
		unsafe {
			modes.free()
		}
	}
	for m in modes {
		aa := tr.compare(va, va, m) or {
			errors.destroy_error(err)
			assert false
			return
		}
		assert aa == 0
		ab := tr.compare(va, vb, m) or {
			errors.destroy_error(err)
			assert false
			return
		}
		ba := tr.compare(vb, va, m) or {
			errors.destroy_error(err)
			assert false
			return
		}
		assert ab == -ba
		bc := tr.compare(vb, vc, m) or {
			errors.destroy_error(err)
			assert false
			return
		}
		ac := tr.compare(va, vc, m) or {
			errors.destroy_error(err)
			assert false
			return
		}
		if ab <= 0 && bc <= 0 {
			assert ac <= 0
		}
	}
}

fn check_diff_vector(input string, exp_nfc string, exp_nfd string, exp_nfkc string, exp_nfkd string, lim TextLimits) {
	tv := view(input) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut c := normalize(tv, .nfc, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		c.destroy()
	}
	mut d := normalize(tv, .nfd, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		d.destroy()
	}
	mut kc := normalize(tv, .nfkc, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		kc.destroy()
	}
	mut kd := normalize(tv, .nfkd, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		kd.destroy()
	}
	assert c.as_str() == exp_nfc
	assert d.as_str() == exp_nfd
	assert kc.as_str() == exp_nfkc
	assert kd.as_str() == exp_nfkd
}

fn test_law_locale_order_and_differential_vectors() {
	mut rng := SplitMix64{
		state: u64(0x20261210c0dec003)
	}
	tr := parse_locale('tr') or {
		errors.destroy_error(err)
		assert false
		return
	}
	for _ in 0 .. 60 {
		mut ra := build_seeded_utf8(mut rng, 4)
		mut rb := build_seeded_utf8(mut rng, 4)
		mut rc := build_seeded_utf8(mut rng, 4)
		check_locale_triplet(tr, ra, rb, rc)
		unsafe {
			ra.free()
			rb.free()
			rc.free()
		}
	}

	// Differential vectors pinned against Python 3.12 unicodedata (UCD 16.0.0)
	lim := TextLimits{
		max_output_bytes:  4096
		max_combining_run: 32
	}
	check_diff_vector('\u212B', '\u00C5', 'A\u030A', '\u00C5', 'A\u030A', lim)
	check_diff_vector('\u01D6', '\u01D6', 'u\u0308\u0304', '\u01D6', 'u\u0308\u0304',
		lim)
	check_diff_vector('\u1FA7', '\u1FA7', '\u03C9\u0314\u0342\u0345', '\u1FA7', '\u03C9\u0314\u0342\u0345',
		lim)
	check_diff_vector('\u0F43', '\u0F42\u0FB7', '\u0F42\u0FB7', '\u0F42\u0FB7', '\u0F42\u0FB7',
		lim)
	check_diff_vector('\u3300', '\u3300', '\u3300', 'アパート', 'アハ\u309Aート',
		lim)
}

fn slow_normalize_oracle(tv TextView, form NormalizationForm, profile UnicodeProfile, lim TextLimits) !OwnedText {
	mut cps, out_cps, out_bytes := normalize_prepare_profile(tv, form, profile, lim)!
	defer {
		unsafe { cps.free() }
	}
	if out_bytes == 0 {
		return OwnedText{
			buf:   []u8{}
			valid: true
		}
	}
	mut out := []u8{len: out_bytes}
	mut pos := 0
	for i := 0; i < out_cps; i++ {
		pos += utf8_encode_into(cps[i], mut out, pos)
	}
	return OwnedText{
		buf:   out
		valid: true
	}
}

fn assert_fast_matches_slow(raw []u8, form NormalizationForm, profile UnicodeProfile, lim TextLimits) {
	tv := view_bytes(raw) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut slow_ok := true
	mut slow_code := 0
	mut slow_out := slow_normalize_oracle(tv, form, profile, lim) or {
		slow_ok = false
		slow_code = errors.code_of(err)
		errors.destroy_error(err)
		OwnedText{}
	}
	defer {
		slow_out.destroy()
	}

	mut fast_ok := true
	mut fast_code := 0
	mut fast_out := normalize_with_profile(tv, form, profile, lim) or {
		fast_ok = false
		fast_code = errors.code_of(err)
		errors.destroy_error(err)
		OwnedText{}
	}
	defer {
		fast_out.destroy()
	}

	assert fast_ok == slow_ok
	if !slow_ok {
		assert fast_code == slow_code
	} else {
		assert bytes.equal_bytes(fast_out.as_bytes(), slow_out.as_bytes())
	}

	// Verify normalize_into_with_profile parity on exact-fit, generous, and undersized (cap - 1) dst
	dst_cap := if slow_ok { slow_out.as_bytes().len } else { 32 }
	mut dst := []u8{len: dst_cap, init: u8(0x5a)}
	mut dst_wide := []u8{len: dst_cap + 16, init: u8(0x6b)}
	defer {
		unsafe {
			dst.free()
			dst_wide.free()
		}
	}
	if n := normalize_into_with_profile(tv, form, profile, mut dst, lim) {
		assert slow_ok
		assert n == slow_out.as_bytes().len
		assert bytes.equal_bytes(dst[..n], slow_out.as_bytes())
	} else {
		into_code := errors.code_of(err)
		errors.destroy_error(err)
		assert !slow_ok
		assert into_code == slow_code
		for b in dst {
			assert b == 0x5a
		}
	}
	if nw := normalize_into_with_profile(tv, form, profile, mut dst_wide, lim) {
		assert slow_ok
		assert nw == slow_out.as_bytes().len
		assert bytes.equal_bytes(dst_wide[..nw], slow_out.as_bytes())
		for i := nw; i < dst_wide.len; i++ {
			assert dst_wide[i] == 0x6b
		}
	} else {
		into_code := errors.code_of(err)
		errors.destroy_error(err)
		assert !slow_ok
		assert into_code == slow_code
	}
	if slow_ok && dst_cap > 0 {
		mut dst_short := []u8{len: dst_cap - 1, init: u8(0x7c)}
		defer {
			unsafe { dst_short.free() }
		}
		if _ := normalize_into_with_profile(tv, form, profile, mut dst_short, lim) {
			assert false
		} else {
			assert errors.code_of(err) == err_buffer_too_small
			errors.destroy_error(err)
			for b in dst_short {
				assert b == 0x7c
			}
		}
	}
}

fn test_law_fast_path_vs_slow_path_differential_oracle() {
	mut forms := [NormalizationForm.nfc, .nfd, .nfkc, .nfkd]
	mut profiles := [UnicodeProfile.u16_0, .u18_0]
	mut tight_lims := [
		TextLimits{
			max_output_bytes:  4096
			max_combining_run: 64
		},
		TextLimits{
			max_output_bytes:  4
			max_combining_run: 2
		},
		TextLimits{
			max_output_bytes:  3
			max_combining_run: 32
		},
		TextLimits{
			max_output_bytes:  8
			max_combining_run: 4
		},
	]
	defer {
		unsafe {
			forms.free()
			profiles.free()
			tight_lims.free()
		}
	}

	// Targeted edge-case corpus: pure ASCII, QC==Yes Latin/CJK, monotonic/non-monotonic marks,
	// QC==Maybe, QC==No, precomposed multi-mark U+1FA7, U18 compat/CCC overrides, Hangul
	edge_cases := [
		'',
		'hello ascii 0123456789',
		'Café résumé naïve',
		'東京大阪123',
		'e\u0323\u0301',
		'e\u0301\u0323',
		'e\u0301',
		'\u00e9',
		'\u1FA7',
		'\u1FA7\u0316',
		'a\u0316\u0317\u0318\u0319\u031A',
		'\u1100\u1161\u11A8',
		'가나다',
		'\u0958',
		'\u209D',
		'\U0001D6A6',
		'\u05C9\u05C8',
		'\uFDFA',
	]
	defer {
		unsafe { (&array(&edge_cases)).free() }
	}
	for s in edge_cases {
		raw := unsafe { s.str.vbytes(s.len) }
		for p in profiles {
			for f in forms {
				for lim in tight_lims {
					assert_fast_matches_slow(raw, f, p, lim)
				}
			}
		}
	}

	// Seeded random corpus across all 4 forms x 2 profiles x generous & tight limits
	mut rng := SplitMix64{
		state: u64(0x20261214c0dec004)
	}
	for _ in 0 .. 40 {
		mut raw := build_seeded_utf8(mut rng, 10)
		for p in profiles {
			for f in forms {
				for lim in tight_lims {
					assert_fast_matches_slow(raw, f, p, lim)
				}
			}
		}
		unsafe { raw.free() }
	}
}

enum OracleGcbKind {
	other
	cr
	lf
	control
	extend
	zwj
	ri
	prepend
	spacing_mark
	hangul_l
	hangul_v
	hangul_t
	hangul_lv
	hangul_lvt
}

fn oracle_gcb_of(cp u32, p UnicodeProfile) OracleGcbKind {
	if cp == 0x000d {
		return .cr
	}
	if cp == 0x000a {
		return .lf
	}
	if cp == 0x200d {
		return .zwj
	}
	if cp >= 0x1f1e6 && cp <= 0x1f1ff {
		return .ri
	}
	if ucd_in_ranges_fixed(unsafe { &u64(&ucd_hangul_l_ranges[0]) }, ucd_hangul_l_ranges.len, cp) {
		return .hangul_l
	}
	if ucd_in_ranges_fixed(unsafe { &u64(&ucd_hangul_v_ranges[0]) }, ucd_hangul_v_ranges.len, cp) {
		return .hangul_v
	}
	if ucd_in_ranges_fixed(unsafe { &u64(&ucd_hangul_t_ranges[0]) }, ucd_hangul_t_ranges.len, cp) {
		return .hangul_t
	}
	if cp >= 0xac00 && cp <= 0xd7a3 {
		return if ((cp - 0xac00) % 28) == 0 { .hangul_lv } else { .hangul_lvt }
	}
	if ucd_in_ranges_fixed(unsafe { &u64(&ucd_control_ranges[0]) }, ucd_control_ranges.len, cp) {
		return .control
	}
	if ucd_range_for(unsafe { &u64(&ucd_extend_ranges[0]) }, ucd_extend_ranges.len, unsafe { &u64(&ucd_u18_extend_overrides[0]) },
		ucd_u18_extend_overrides.len, cp, p) {
		return .extend
	}
	if ucd_range_for(unsafe { &u64(&ucd_spacing_ranges[0]) }, ucd_spacing_ranges.len, unsafe { &u64(&ucd_u18_spacing_overrides[0]) },
		ucd_u18_spacing_overrides.len, cp, p) {
		return .spacing_mark
	}
	if ucd_range_for(unsafe { &u64(&ucd_prepend_ranges[0]) }, ucd_prepend_ranges.len, unsafe { &u64(&ucd_u18_prepend_overrides[0]) },
		ucd_u18_prepend_overrides.len, cp, p) {
		return .prepend
	}
	return .other
}

fn oracle_is_extpic(cp u32, p UnicodeProfile) bool {
	return ucd_range_for(unsafe { &u64(&ucd_ext_picto_ranges[0]) }, ucd_ext_picto_ranges.len,
		unsafe { &u64(&ucd_u18_ext_picto_overrides[0]) }, ucd_u18_ext_picto_overrides.len, cp, p)
}

fn oracle_is_incb_cons(cp u32, p UnicodeProfile) bool {
	return ucd_range_for(unsafe { &u64(&ucd_incb_cons_ranges[0]) }, ucd_incb_cons_ranges.len,
		unsafe { &u64(&ucd_u18_incb_cons_overrides[0]) }, ucd_u18_incb_cons_overrides.len, cp, p)
}

fn oracle_is_incb_link(cp u32, p UnicodeProfile) bool {
	return ucd_range_for(unsafe { &u64(&ucd_incb_linker_ranges[0]) }, ucd_incb_linker_ranges.len,
		unsafe { &u64(&ucd_u18_incb_linker_overrides[0]) }, ucd_u18_incb_linker_overrides.len,
		cp, p)
}

fn oracle_is_incb_ext(cp u32, p UnicodeProfile) bool {
	return ucd_range_for(unsafe { &u64(&ucd_incb_extend_ranges[0]) }, ucd_incb_extend_ranges.len,
		unsafe { &u64(&ucd_u18_incb_extend_overrides[0]) }, ucd_u18_incb_extend_overrides.len,
		cp, p)
}

fn oracle_next_grapheme(ptr &u8, len int, start int, profile UnicodeProfile) int {
	is_u18 := profile == .u18_0
	first_cp, first_n := utf8_decode_at(ptr, len, start)
	if first_n <= 0 {
		return start
	}
	mut cur_pos := start + first_n
	mut prev_gcb := oracle_gcb_of(first_cp, profile)
	mut extpic_state := if oracle_is_extpic(first_cp, profile) { 1 } else { 0 }
	mut incb_state := if is_u18 {
		if oracle_is_incb_link(first_cp, profile) { 2 } else { 0 }
	} else {
		if oracle_is_incb_cons(first_cp, profile) { 1 } else { 0 }
	}
	mut ri_odd := prev_gcb == .ri
	for cur_pos < len {
		next_cp, next_n := utf8_decode_at(ptr, len, cur_pos)
		if next_n <= 0 {
			break
		}
		next_gcb := oracle_gcb_of(next_cp, profile)
		if prev_gcb == .cr && next_gcb == .lf {
			cur_pos += next_n
			prev_gcb = next_gcb
			extpic_state = 0
			incb_state = 0
			ri_odd = false
			continue
		}
		if prev_gcb == .control || prev_gcb == .cr || prev_gcb == .lf {
			break
		}
		if next_gcb == .control || next_gcb == .cr || next_gcb == .lf {
			break
		}
		mut join := false
		if prev_gcb == .hangul_l && (next_gcb == .hangul_l || next_gcb == .hangul_v
			|| next_gcb == .hangul_lv || next_gcb == .hangul_lvt) {
			join = true
		} else if (prev_gcb == .hangul_lv || prev_gcb == .hangul_v)
			&& (next_gcb == .hangul_v || next_gcb == .hangul_t) {
			join = true
		} else if (prev_gcb == .hangul_lvt || prev_gcb == .hangul_t) && next_gcb == .hangul_t {
			join = true
		} else if next_gcb == .extend || next_gcb == .zwj || next_gcb == .spacing_mark {
			join = true
		} else if prev_gcb == .prepend {
			join = true
		} else if incb_state == 2 && oracle_is_incb_cons(next_cp, profile) {
			join = true
		} else if extpic_state == 2 && oracle_is_extpic(next_cp, profile) {
			join = true
		} else if prev_gcb == .ri && next_gcb == .ri && ri_odd {
			join = true
		}
		if !join {
			break
		}
		if extpic_state == 2 && oracle_is_extpic(next_cp, profile) {
			extpic_state = 1
		} else if extpic_state == 1 && next_gcb == .extend {
			extpic_state = 1
		} else if extpic_state == 1 && next_gcb == .zwj {
			extpic_state = 2
		} else if oracle_is_extpic(next_cp, profile) {
			extpic_state = 1
		} else {
			extpic_state = 0
		}
		if is_u18 {
			if oracle_is_incb_link(next_cp, profile) {
				incb_state = 2
			} else if incb_state == 2 && oracle_is_incb_ext(next_cp, profile) {
				incb_state = 2
			} else {
				incb_state = 0
			}
		} else {
			if incb_state >= 1 && oracle_is_incb_link(next_cp, profile) {
				incb_state = 2
			} else if incb_state == 2 && oracle_is_incb_cons(next_cp, profile) {
				incb_state = 1
			} else if incb_state >= 1 && oracle_is_incb_ext(next_cp, profile) {
			} else if oracle_is_incb_cons(next_cp, profile) {
				incb_state = 1
			} else {
				incb_state = 0
			}
		}
		ri_odd = if next_gcb == .ri { !ri_odd } else { false }
		cur_pos += next_n
		prev_gcb = next_gcb
	}
	return cur_pos
}

fn check_dfa_matches_oracle(raw []u8, profile UnicodeProfile) {
	tv := view_bytes(raw) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut it := tv.graphemes_with_profile(profile) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut pos := 0
	ptr := unsafe { &u8(raw.data) }
	for pos < raw.len {
		exp_end := oracle_next_grapheme(ptr, raw.len, pos, profile)
		got := it.next() or {
			assert false
			return
		}
		assert got.start == pos && got.end == exp_end
		pos = exp_end
	}
	assert it.next() == none
}

fn oracle_prop_class(cp u32, p UnicodeProfile) u8 {
	gcb := oracle_gcb_of(cp, p)
	ep := oracle_is_extpic(cp, p)
	ic := oracle_is_incb_cons(cp, p)
	il := oracle_is_incb_link(cp, p)
	ie := oracle_is_incb_ext(cp, p)
	return match gcb {
		.control { u8(1) }
		.lf { u8(2) }
		.cr { u8(3) }
		.prepend { u8(6) }
		.spacing_mark { u8(7) }
		.hangul_l { u8(10) }
		.hangul_v { u8(11) }
		.hangul_t { u8(12) }
		.zwj { u8(15) }
		.hangul_lv { u8(16) }
		.hangul_lvt { u8(17) }
		.ri { u8(18) }
		.extend {
			if il {
				u8(9)
			} else if ie {
				u8(5)
			} else {
				u8(14)
			}
		}
		.other {
			if ep {
				u8(4)
			} else if ic {
				u8(8)
			} else if il {
				u8(13)
			} else {
				u8(0)
			}
		}
	}
}

fn test_law_grapheme_dfa_vs_ucd_reference_oracle() {
	// 1. 100% EXHAUSTIVE property-class parity over ALL 1,112,064 Unicode scalar values
	// (0x0000..0x10FFFF excl. surrogates) for BOTH .u16_0 and .u18_0, including classes 13, 14 & Plane 14!
	s1_16 := unsafe { &u8(&grapheme_u16_stage1[0]) }
	s1_18 := unsafe { &u8(&grapheme_u18_stage1[0]) }
	s2 := unsafe { &u8(&grapheme_stage2[0]) }
	mut seen_mask := u32(0)
	for cp := u32(0); cp <= 0x10ffff; cp++ {
		if cp >= 0xd800 && cp <= 0xdfff {
			continue
		}
		got16 := grapheme_prop_class(cp, .u16_0, s1_16, s2)
		exp16 := oracle_prop_class(cp, .u16_0)
		assert got16 == exp16
		got18 := grapheme_prop_class(cp, .u18_0, s1_18, s2)
		exp18 := oracle_prop_class(cp, .u18_0)
		assert got18 == exp18
		seen_mask |= (u32(1) << got16) | (u32(1) << got18)
	}
	// Verify every one of the 19 distinct UAX #29 property classes (0..18) was observed and matched!
	assert seen_mask == (u32(1) << 19) - 1

	// 2. Combinatorial 3-codepoint differential oracle across all 19 UAX #29 property classes (U16 & U18)
	mut reps := [
		u32(0x0061), // other
		0x0000, // ctrl
		0x000a, // lf
		0x000d, // cr
		0x1f600, // extpic
		0x0301, // ext + incb_ext
		0x0600, // prepend
		0x0903, // spacing_mark
		0x0915, // incb_cons
		0x094d, // ext + incb_linker
		0x1100, // hangul L
		0x1161, // hangul V
		0x11a8, // hangul T
		0x11a3a, // U16 prepend / U18 negative override
		0x1039, // U16 incb_ext / U18 incb_linker
		0x2605, // U16 extpic / U18 negative override
		0x200d, // zwj + incb_ext
		0xac00, // hangul LV
		0xac01, // hangul LVT
		0x1f1fa, // RI
		0xe0100, // Plane 14 Extend
	]
	defer {
		unsafe { reps.free() }
	}
	mut buf := []u8{len: 16}
	defer {
		unsafe { buf.free() }
	}
	for a in reps {
		na := utf8_encode_into(a, mut buf, 0)
		for b in reps {
			nb := utf8_encode_into(b, mut buf, na)
			for c in reps {
				nc := utf8_encode_into(c, mut buf, na + nb)
				check_dfa_matches_oracle(buf[..na + nb + nc], .u16_0)
				check_dfa_matches_oracle(buf[..na + nb + nc], .u18_0)
			}
		}
	}
}
