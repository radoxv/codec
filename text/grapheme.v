module text

// Grapheme represents a UAX #29 extended grapheme cluster byte span [start..end).
pub struct Grapheme {
pub:
	start int
	end   int
}

// byte_len returns the UTF-8 byte length of the grapheme cluster.
pub fn (g Grapheme) byte_len() int {
	return g.end - g.start
}

// slice_of returns a TextView covering this grapheme cluster within tv.
pub fn (g Grapheme) slice_of(tv TextView) !TextView {
	return tv.slice_bytes(g.start, g.end)
}

// GraphemeIter iterates over UAX #29 extended grapheme clusters with zero heap allocation.
pub struct GraphemeIter {
	ptr     &u8 = unsafe { nil }
	len     int
	valid   bool
	profile UnicodeProfile = .u16_0
mut:
	pos int
}

enum GcbKind {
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

@[inline]
fn gcb_of(cp u32, profile UnicodeProfile) GcbKind {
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
	if ucd_is_hangul_l_for(cp, profile) {
		return .hangul_l
	}
	if ucd_is_hangul_v_for(cp, profile) {
		return .hangul_v
	}
	if ucd_is_hangul_t_for(cp, profile) {
		return .hangul_t
	}
	if cp >= 0xac00 && cp <= 0xd7a3 {
		if ((cp - 0xac00) % 28) == 0 {
			return .hangul_lv
		}
		return .hangul_lvt
	}
	if ucd_is_control_for(cp, profile) {
		return .control
	}
	if ucd_is_extend_for(cp, profile) {
		return .extend
	}
	if ucd_is_spacing_mark_for(cp, profile) {
		return .spacing_mark
	}
	if ucd_is_prepend_for(cp, profile) {
		return .prepend
	}
	return .other
}

// next returns the next UAX #29 extended grapheme cluster or none when exhausted.
pub fn (mut it GraphemeIter) next() ?Grapheme {
	if !it.valid || it.pos >= it.len || it.ptr == unsafe { nil }
		|| (it.profile != .u16_0 && it.profile != .u18_0) {
		return none
	}
	profile := it.profile
	is_u18 := profile == .u18_0
	start := it.pos
	first_cp, first_n := utf8_decode_at(it.ptr, it.len, start)
	if first_n <= 0 {
		return none
	}
	mut cur_pos := start + first_n
	mut prev_cp := first_cp
	mut prev_gcb := gcb_of(first_cp, profile)

	// GB11 state: 0=none, 1=ExtPic Extend*, 2=ExtPic Extend* ZWJ
	mut extpic_state := if ucd_is_extended_pictographic_for(first_cp, profile) { 1 } else { 0 }
	// GB9c state:
	// - u16_0 (UAX #29 16.0.0): 0=none, 1=Consonant [Extend|Linker]*, 2=Consonant ... Linker [Extend|Linker]*
	// - u18_0 (UAX #29 18.0.0): 0=none, 2=Linker Extend*
	mut incb_state := if is_u18 {
		if ucd_is_incb_linker_for(first_cp, profile) {
			2
		} else {
			0
		}
	} else {
		if ucd_is_incb_consonant_for(first_cp, profile) {
			1
		} else {
			0
		}
	}
	// GB12/13 state: true when an odd number of consecutive RIs have been consumed in this cluster.
	mut ri_odd := prev_gcb == .ri

	for cur_pos < it.len {
		next_cp, next_n := utf8_decode_at(it.ptr, it.len, cur_pos)
		if next_n <= 0 {
			break
		}
		next_gcb := gcb_of(next_cp, profile)

		// GB3: CR x LF
		if prev_gcb == .cr && next_gcb == .lf {
			cur_pos += next_n
			prev_cp = next_cp
			prev_gcb = next_gcb
			extpic_state = 0
			incb_state = 0
			ri_odd = false
			continue
		}
		// GB4: (Control | CR | LF) ÷
		if prev_gcb == .control || prev_gcb == .cr || prev_gcb == .lf {
			break
		}
		// GB5: ÷ (Control | CR | LF)
		if next_gcb == .control || next_gcb == .cr || next_gcb == .lf {
			break
		}

		// GB6: L x (L | V | LV | LVT)
		mut join := false
		if prev_gcb == .hangul_l && (next_gcb == .hangul_l || next_gcb == .hangul_v
			|| next_gcb == .hangul_lv || next_gcb == .hangul_lvt) {
			join = true
		} else if (prev_gcb == .hangul_lv || prev_gcb == .hangul_v)
			&& (next_gcb == .hangul_v || next_gcb == .hangul_t) {
			// GB7: (LV | V) x (V | T)
			join = true
		} else if (prev_gcb == .hangul_lvt || prev_gcb == .hangul_t) && next_gcb == .hangul_t {
			// GB8: (LVT | T) x T
			join = true
		} else if next_gcb == .extend || next_gcb == .zwj {
			// GB9: x (Extend | ZWJ)
			join = true
		} else if next_gcb == .spacing_mark {
			// GB9a: x SpacingMark
			join = true
		} else if prev_gcb == .prepend {
			// GB9b: Prepend x
			join = true
		} else if incb_state == 2 && ucd_is_incb_consonant_for(next_cp, profile) {
			// GB9c: U16 Consonant [Extend|Linker]* Linker [Extend|Linker]* x Consonant;
			//       U18 Linker Extend* x Consonant.
			join = true
		} else if extpic_state == 2 && ucd_is_extended_pictographic_for(next_cp, profile) {
			// GB11: ExtPic Extend* ZWJ x ExtPic
			join = true
		} else if prev_gcb == .ri && next_gcb == .ri && ri_odd {
			// GB12 / GB13: sot (RI RI)* RI x RI
			join = true
		}

		if !join {
			break
		}

		// Update GB11 state
		if extpic_state == 2 && ucd_is_extended_pictographic_for(next_cp, profile) {
			extpic_state = 1
		} else if extpic_state == 1 && next_gcb == .extend {
			extpic_state = 1
		} else if extpic_state == 1 && next_gcb == .zwj {
			extpic_state = 2
		} else if ucd_is_extended_pictographic_for(next_cp, profile) {
			extpic_state = 1
		} else {
			extpic_state = 0
		}

		// Update GB9c state
		if is_u18 {
			if ucd_is_incb_linker_for(next_cp, profile) {
				incb_state = 2
			} else if incb_state == 2 && ucd_is_incb_extend_for(next_cp, profile) {
				incb_state = 2
			} else {
				incb_state = 0
			}
		} else {
			if incb_state >= 1 && ucd_is_incb_linker_for(next_cp, profile) {
				incb_state = 2
			} else if incb_state == 2 && ucd_is_incb_consonant_for(next_cp, profile) {
				incb_state = 1
			} else if incb_state >= 1 && ucd_is_incb_extend_for(next_cp, profile) {
				// preserve incb_state (1 or 2) across InCB=Extend
			} else if ucd_is_incb_consonant_for(next_cp, profile) {
				incb_state = 1
			} else {
				incb_state = 0
			}
		}

		// Update GB12/13 state
		if next_gcb == .ri {
			ri_odd = !ri_odd
		} else {
			ri_odd = false
		}

		_ = prev_cp
		cur_pos += next_n
		prev_cp = next_cp
		prev_gcb = next_gcb
	}

	it.pos = cur_pos
	return Grapheme{
		start: start
		end:   cur_pos
	}
}
