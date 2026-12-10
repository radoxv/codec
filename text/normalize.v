module text

import base.errors

struct DecompCounter {
	compat            bool
	max_combining_run int
	max_output_bytes  u64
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
		dc.count += if (s_index % 28) > 0 { 3 } else { 2 }
		if u64(dc.count) > dc.max_output_bytes {
			dc.exceed_bytes = true
		}
		return
	}
	if dc.compat {
		off, n := ucd_lookup_compat_decomp(cp)
		if off >= 0 {
			for i := 0; i < n; i++ {
				dc.push_cp(ucd_compat_pool[off + i])
				if dc.exceed_run || dc.exceed_bytes {
					return
				}
			}
			return
		}
	}
	off, n := ucd_lookup_canon_decomp(cp)
	if off >= 0 {
		for i := 0; i < n; i++ {
			dc.push_cp(ucd_canon_pool[off + i])
			if dc.exceed_run || dc.exceed_bytes {
				return
			}
		}
		return
	}
	if ucd_ccc(cp) > 0 {
		dc.cur_run++
		if dc.cur_run > dc.max_combining_run {
			dc.exceed_run = true
			return
		}
	} else {
		dc.cur_run = 0
	}
	dc.count++
	if u64(dc.count) > dc.max_output_bytes {
		dc.exceed_bytes = true
	}
}

struct DecompWriter {
	compat bool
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
		off, n := ucd_lookup_compat_decomp(cp)
		if off >= 0 {
			for i := 0; i < n; i++ {
				dw.push_cp(ucd_compat_pool[off + i])
			}
			return
		}
	}
	off, n := ucd_lookup_canon_decomp(cp)
	if off >= 0 {
		for i := 0; i < n; i++ {
			dw.push_cp(ucd_canon_pool[off + i])
		}
		return
	}
	dw.buf[dw.pos] = cp
	dw.pos++
}

fn canonical_order(mut cps []u32) {
	n := cps.len
	mut i := 0
	for i < n {
		if ucd_ccc(cps[i]) == 0 {
			i++
			continue
		}
		run_start := i
		mut j := i + 1
		for j < n && ucd_ccc(cps[j]) > 0 {
			j++
		}
		// Stable insertion sort on cps[run_start..j] by ascending CCC
		for k := run_start + 1; k < j; k++ {
			key := cps[k]
			key_ccc := ucd_ccc(key)
			mut m := k - 1
			for m >= run_start && ucd_ccc(cps[m]) > key_ccc {
				cps[m + 1] = cps[m]
				m--
			}
			cps[m + 1] = key
		}
		i = j
	}
}

fn canonical_compose(mut cps []u32) int {
	if cps.len == 0 {
		return 0
	}
	mut starter_idx := -1
	mut last_ccc := u8(0)
	mut out_len := 0
	for i := 0; i < cps.len; i++ {
		ch := cps[i]
		ch_ccc := ucd_ccc(ch)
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
			comp := ucd_compose_pair(starter, ch)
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

fn normalize_prepare(input TextView, form NormalizationForm, limits TextLimits) !([]u32, int, int) {
	if !input.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'text view is uninitialized')
	}
	if form == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'normalization form must not be unset')
	}
	limits.validate()!

	compat := form == .nfkc || form == .nfkd
	compose := form == .nfc || form == .nfkc

	mut dc := DecompCounter{
		compat:            compat
		max_combining_run: limits.max_combining_run
		max_output_bytes:  limits.max_output_bytes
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
		compat: compat
		buf:    []u32{len: dc.count}
	}
	mut it2 := input.codepoints()
	for span in it2 {
		dw.push_cp(span.cp)
	}

	canonical_order(mut dw.buf)
	out_cps := if compose { canonical_compose(mut dw.buf) } else { dw.buf.len }

	mut out_bytes := 0
	for i := 0; i < out_cps; i++ {
		out_bytes += utf8_cp_byte_len(dw.buf[i])
	}
	if u64(out_bytes) > limits.max_output_bytes {
		unsafe {
			dw.buf.free()
		}
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'normalized output exceeds max_output_bytes')
	}
	return dw.buf, out_cps, out_bytes
}

// normalize_into normalizes input according to form into dst, returning the byte count written.
// Error-atomic: dst is completely untouched on any error.
pub fn normalize_into(input TextView, form NormalizationForm, mut dst []u8, limits TextLimits) !int {
	mut cps, out_cps, out_bytes := normalize_prepare(input, form, limits)!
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

// normalize normalizes input according to form and returns an OwnedText buffer.
pub fn normalize(input TextView, form NormalizationForm, limits TextLimits) !OwnedText {
	mut cps, out_cps, out_bytes := normalize_prepare(input, form, limits)!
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
