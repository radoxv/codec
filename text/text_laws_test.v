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
