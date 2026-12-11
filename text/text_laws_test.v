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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
				errors.destroy_error_payload(err)
				unsafe {
					err.free()
				}
			}
		}
	}
	assert cp_bytes == tv.byte_len()

	// Grapheme byte conservation
	mut gr_bytes := 0
	mut g_prev := 0
	for g in tv.graphemes() {
		assert g.start == g_prev
		assert g.end > g.start
		gr_bytes += g.byte_len()
		g_prev = g.end
	}
	assert gr_bytes == tv.byte_len()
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut forms := [NormalizationForm.nfc, .nfd, .nfkc, .nfkd]
	defer {
		unsafe {
			forms.free()
		}
	}
	for f in forms {
		mut once := normalize(tv, f, lim) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		once_tv := once.as_view() or {
			once.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut twice := normalize(once_tv, f, lim) or {
			once.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert bytes.equal_bytes(once.as_bytes(), twice.as_bytes())
		twice.destroy()
		once.destroy()
	}

	// Canonical equivalence: NFD(NFC(x)) == NFD(x)
	mut nfc1 := normalize(tv, .nfc, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfc1.destroy()
	}
	nfc1_tv := nfc1.as_view() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut nfd_of_nfc := normalize(nfc1_tv, .nfd, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfd_of_nfc.destroy()
	}
	mut nfd1 := normalize(tv, .nfd, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		nfd1.destroy()
	}
	assert bytes.equal_bytes(nfd_of_nfc.as_bytes(), nfd1.as_bytes())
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	vb := view_bytes(rb) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	vc := view_bytes(rc) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert aa == 0
		ab := tr.compare(va, vb, m) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		ba := tr.compare(vb, va, m) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert ab == -ba
		bc := tr.compare(vb, vc, m) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		ac := tr.compare(va, vc, m) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut c := normalize(tv, .nfc, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		c.destroy()
	}
	mut d := normalize(tv, .nfd, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		d.destroy()
	}
	mut kc := normalize(tv, .nfkc, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		kc.destroy()
	}
	mut kd := normalize(tv, .nfkd, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
