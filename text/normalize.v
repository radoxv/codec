module text

import base.errors
import kernels.bytes

struct DecompCounter {
	compat            bool
	profile           UnicodeProfile
	max_combining_run int
	effective_max_cps int
mut:
	count        int
	cur_run      int
	exceed_run   bool
	exceed_bytes bool
}

fn (mut dc DecompCounter) push_cp(cp u32) {
	if dc.exceed_run || dc.exceed_bytes {
		return
	}
	if cp >= 0xac00 && cp <= 0xd7a3 {
		// Hangul L, V [, T] all have CCC == 0
		dc.cur_run = 0
		s_index := cp - 0xac00
		inc := if (s_index % 28) > 0 { 3 } else { 2 }
		if inc > dc.effective_max_cps - dc.count {
			dc.exceed_bytes = true
			return
		}
		dc.count += inc
		return
	}
	if dc.compat {
		off, n, from_u18 := ucd_lookup_compat_decomp_for(cp, dc.profile)
		if off >= 0 {
			for i := 0; i < n; i++ {
				sub := if from_u18 {
					ucd_u18_compat_pool[off + i]
				} else {
					ucd_compat_pool[off + i]
				}
				dc.push_cp(sub)
				if dc.exceed_run || dc.exceed_bytes {
					return
				}
			}
			return
		}
	}
	off, n := ucd_lookup_canon_decomp_for(cp, dc.profile)
	if off >= 0 {
		for i := 0; i < n; i++ {
			dc.push_cp(ucd_canon_pool[off + i])
			if dc.exceed_run || dc.exceed_bytes {
				return
			}
		}
		return
	}
	if ucd_ccc_for(cp, dc.profile) > 0 {
		dc.cur_run++
		if dc.cur_run > dc.max_combining_run {
			dc.exceed_run = true
			return
		}
	} else {
		dc.cur_run = 0
	}
	if 1 > dc.effective_max_cps - dc.count {
		dc.exceed_bytes = true
		return
	}
	dc.count++
}

struct DecompWriter {
	compat  bool
	profile UnicodeProfile
mut:
	buf []u32
	pos int
}

fn (mut dw DecompWriter) push_cp(cp u32) {
	if cp >= 0xac00 && cp <= 0xd7a3 {
		s_index := cp - 0xac00
		l := u32(0x1100) + s_index / 588
		v := u32(0x1161) + (s_index % 588) / 28
		t_idx := s_index % 28
		dw.buf[dw.pos] = l
		dw.buf[dw.pos + 1] = v
		dw.pos += 2
		if t_idx > 0 {
			dw.buf[dw.pos] = u32(0x11a7) + t_idx
			dw.pos++
		}
		return
	}
	if dw.compat {
		off, n, from_u18 := ucd_lookup_compat_decomp_for(cp, dw.profile)
		if off >= 0 {
			for i := 0; i < n; i++ {
				sub := if from_u18 {
					ucd_u18_compat_pool[off + i]
				} else {
					ucd_compat_pool[off + i]
				}
				dw.push_cp(sub)
			}
			return
		}
	}
	off, n := ucd_lookup_canon_decomp_for(cp, dw.profile)
	if off >= 0 {
		for i := 0; i < n; i++ {
			dw.push_cp(ucd_canon_pool[off + i])
		}
		return
	}
	dw.buf[dw.pos] = cp
	dw.pos++
}

fn canonical_order(mut cps []u32, profile UnicodeProfile) {
	n := cps.len
	mut i := 0
	for i < n {
		if ucd_ccc_for(cps[i], profile) == 0 {
			i++
			continue
		}
		run_start := i
		mut j := i + 1
		for j < n && ucd_ccc_for(cps[j], profile) > 0 {
			j++
		}
		// Stable insertion sort on cps[run_start..j] by ascending CCC
		for k := run_start + 1; k < j; k++ {
			key := cps[k]
			key_ccc := ucd_ccc_for(key, profile)
			mut m := k - 1
			for m >= run_start && ucd_ccc_for(cps[m], profile) > key_ccc {
				cps[m + 1] = cps[m]
				m--
			}
			cps[m + 1] = key
		}
		i = j
	}
}

fn canonical_compose(mut cps []u32, profile UnicodeProfile) int {
	if cps.len == 0 {
		return 0
	}
	mut starter_idx := -1
	mut last_ccc := u8(0)
	mut out_len := 0
	for i := 0; i < cps.len; i++ {
		ch := cps[i]
		ch_ccc := ucd_ccc_for(ch, profile)
		if starter_idx >= 0 && (last_ccc < ch_ccc || last_ccc == 0) {
			starter := cps[starter_idx]
			// Algorithmic Hangul L + V -> LV
			if starter >= 0x1100 && starter <= 0x1112 && ch >= 0x1161 && ch <= 0x1175 {
				l_idx := starter - 0x1100
				v_idx := ch - 0x1161
				cps[starter_idx] = 0xac00 + (l_idx * 21 + v_idx) * 28
				continue
			}
			// Algorithmic Hangul LV + T -> LVT
			if starter >= 0xac00 && starter <= 0xd7a3 && ((starter - 0xac00) % 28) == 0
				&& ch >= 0x11a8 && ch <= 0x11c2 {
				t_idx := ch - 0x11a7
				cps[starter_idx] = starter + t_idx
				continue
			}
			comp := ucd_compose_pair_for(starter, ch, profile)
			if comp != 0 {
				cps[starter_idx] = comp
				continue
			}
		}
		cps[out_len] = ch
		if ch_ccc == 0 {
			starter_idx = out_len
			last_ccc = 0
		} else {
			last_ccc = ch_ccc
		}
		out_len++
	}
	return out_len
}

fn validate_normalize_args(input TextView, form NormalizationForm, profile UnicodeProfile, limits TextLimits) ! {
	if !input.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'text view is uninitialized')
	}
	if form == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'normalization form must not be unset')
	}
	profile.validate()!
	limits.validate()!
}

// quick_check_can_bypass returns true only when every codepoint has Quick_Check == Yes
// (never Maybe or No), CCC is non-decreasing across every combining run, and both
// decomposed combining-run and decomposed codepoint ceilings are provably within limits.
fn quick_check_can_bypass(input TextView, form NormalizationForm, profile UnicodeProfile, limits TextLimits) bool {
	if u64(input.len) > limits.max_output_bytes || input.len > max_int / 4 {
		return false
	}
	compose := form == .nfc || form == .nfkc
	// In .nfc/.nfkc, a precomposed QC==Yes starter can canonically decompose into
	// up to 4 codepoints (1 starter + 3 combining marks, e.g. U+1FA7).
	mut last_ccc := u8(0)
	mut cur_run := 0
	mut max_allowed_run := limits.max_combining_run
	mut ascii_cps := 0
	mut non_ascii_cps := 0
	mut pos := 0
	for pos < input.len {
		b0 := unsafe { input.ptr[pos] }
		if b0 < 0x80 {
			last_ccc = 0
			cur_run = 0
			max_allowed_run = limits.max_combining_run
			ascii_cps++
			pos++
			continue
		}
		cp, n := utf8_decode_at(input.ptr, input.len, pos)
		if n <= 0 {
			return false
		}
		pos += n
		if !ucd_qc_is_yes(cp, form, profile) {
			return false
		}
		ccc := ucd_ccc_for(cp, profile)
		if ccc > 0 {
			if last_ccc > ccc {
				return false
			}
			cur_run++
			if cur_run > max_allowed_run {
				return false
			}
			last_ccc = ccc
		} else {
			if compose {
				if limits.max_combining_run < 3 {
					return false
				}
				max_allowed_run = limits.max_combining_run - 3
			} else {
				max_allowed_run = limits.max_combining_run
			}
			cur_run = 0
			last_ccc = 0
		}
		non_ascii_cps++
	}
	if compose {
		rem := limits.max_output_bytes - u64(ascii_cps)
		if u64(non_ascii_cps) > rem / 4 {
			return false
		}
	}
	return true
}

fn normalize_prepare_profile(input TextView, form NormalizationForm, profile UnicodeProfile, limits TextLimits) !([]u32, int, int) {
	validate_normalize_args(input, form, profile, limits)!

	compat := form == .nfkc || form == .nfkd
	compose := form == .nfc || form == .nfkc

	max_alloc_cps := max_int / 4
	effective_max_cps := if limits.max_output_bytes > u64(max_alloc_cps) {
		max_alloc_cps
	} else {
		int(limits.max_output_bytes)
	}
	effective_max_bytes := if limits.max_output_bytes > u64(max_int) {
		max_int
	} else {
		int(limits.max_output_bytes)
	}

	mut dc := DecompCounter{
		compat:            compat
		profile:           profile
		max_combining_run: limits.max_combining_run
		effective_max_cps: effective_max_cps
	}
	mut it1 := input.codepoints()
	for span in it1 {
		dc.push_cp(span.cp)
		if dc.exceed_run {
			return errors.new_literal(err_combining_run_exceeded, .limit_exceeded, 'combining character run exceeds limit')
		}
		if dc.exceed_bytes {
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'normalized output exceeds max_output_bytes')
		}
	}

	if dc.count == 0 {
		return []u32{}, 0, 0
	}

	mut dw := DecompWriter{
		compat:  compat
		profile: profile
		buf:     []u32{len: dc.count}
	}
	mut it2 := input.codepoints()
	for span in it2 {
		dw.push_cp(span.cp)
	}

	canonical_order(mut dw.buf, profile)
	out_cps := if compose { canonical_compose(mut dw.buf, profile) } else { dw.buf.len }

	mut out_bytes := 0
	for i := 0; i < out_cps; i++ {
		cp_len := utf8_cp_byte_len(dw.buf[i])
		if cp_len > effective_max_bytes - out_bytes {
			unsafe {
				dw.buf.free()
			}
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'normalized output exceeds max_output_bytes')
		}
		out_bytes += cp_len
	}
	return dw.buf, out_cps, out_bytes
}

// normalize_into_with_profile normalizes input under the explicit UnicodeProfile into dst,
// returning the byte count written. Error-atomic: dst is untouched on any error.
pub fn normalize_into_with_profile(input TextView, form NormalizationForm, profile UnicodeProfile, mut dst []u8, limits TextLimits) !int {
	validate_normalize_args(input, form, profile, limits)!
	raw := input.as_bytes()
	if raw.len == 0 {
		return 0
	}
	// Fast path 1: pure ASCII is already normalized in all forms and profiles (0 heap allocs).
	if bytes.is_ascii(raw) {
		if u64(raw.len) > limits.max_output_bytes {
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'normalized output exceeds max_output_bytes')
		}
		if raw.len > dst.len {
			return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small')
		}
		unsafe {
			vmemmove(dst.data, raw.data, raw.len)
		}
		return raw.len
	}
	// Fast path 2: UAX #15 Quick_Check == Yes with monotonic CCC and proved limits (0 heap allocs).
	if quick_check_can_bypass(input, form, profile, limits) {
		if raw.len > dst.len {
			return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small')
		}
		unsafe {
			vmemmove(dst.data, raw.data, raw.len)
		}
		return raw.len
	}
	mut cps, out_cps, out_bytes := normalize_prepare_profile(input, form, profile, limits)!
	defer {
		unsafe {
			cps.free()
		}
	}
	if out_bytes > dst.len {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small')
	}
	mut pos := 0
	for i := 0; i < out_cps; i++ {
		pos += utf8_encode_into(cps[i], mut dst, pos)
	}
	return out_bytes
}

// normalize_with_profile normalizes input under the explicit UnicodeProfile and returns OwnedText.
pub fn normalize_with_profile(input TextView, form NormalizationForm, profile UnicodeProfile, limits TextLimits) !OwnedText {
	validate_normalize_args(input, form, profile, limits)!
	raw := input.as_bytes()
	if raw.len == 0 {
		return OwnedText{
			buf:   []u8{}
			valid: true
		}
	}
	// Fast path 1: pure ASCII (0 []u32 allocations).
	if bytes.is_ascii(raw) {
		if u64(raw.len) > limits.max_output_bytes {
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'normalized output exceeds max_output_bytes')
		}
		mut out := []u8{len: raw.len}
		unsafe {
			vmemcpy(out.data, raw.data, raw.len)
		}
		return OwnedText{
			buf:   out
			valid: true
		}
	}
	// Fast path 2: UAX #15 Quick_Check == Yes with monotonic CCC and proved limits (0 []u32 allocations).
	if quick_check_can_bypass(input, form, profile, limits) {
		mut out := []u8{len: raw.len}
		unsafe {
			vmemcpy(out.data, raw.data, raw.len)
		}
		return OwnedText{
			buf:   out
			valid: true
		}
	}
	mut cps, out_cps, out_bytes := normalize_prepare_profile(input, form, profile, limits)!
	defer {
		unsafe {
			cps.free()
		}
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

// normalize_into normalizes input according to form using the frozen 16.0.0 profile into dst,
// returning the byte count written. Error-atomic: dst is completely untouched on any error.
pub fn normalize_into(input TextView, form NormalizationForm, mut dst []u8, limits TextLimits) !int {
	return normalize_into_with_profile(input, form, .u16_0, mut dst, limits)
}

// normalize normalizes input according to form using the frozen 16.0.0 profile
// and returns an OwnedText buffer.
pub fn normalize(input TextView, form NormalizationForm, limits TextLimits) !OwnedText {
	return normalize_with_profile(input, form, .u16_0, limits)
}
