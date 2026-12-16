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

// grapheme_prop_class_high resolves UAX #29 property classes for supplementary
// planes >= U+E0000 (Plane 14 tags/variation selectors) directly from the
// authoritative UCD range/override tables.
fn grapheme_prop_class_high(cp u32, profile UnicodeProfile) u8 {
	ext := ucd_is_extend_for(cp, profile)
	incb_ext := ucd_is_incb_extend_for(cp, profile)
	if ucd_is_control_for(cp, profile) {
		return 1
	}
	if ext {
		if ucd_is_incb_linker_for(cp, profile) {
			return 9
		}
		return if incb_ext { u8(5) } else { u8(14) }
	}
	if ucd_is_spacing_mark_for(cp, profile) {
		return 7
	}
	if ucd_is_prepend_for(cp, profile) {
		return 6
	}
	if ucd_is_hangul_l_for(cp, profile) {
		return 10
	}
	if ucd_is_hangul_v_for(cp, profile) {
		return 11
	}
	if ucd_is_hangul_t_for(cp, profile) {
		return 12
	}
	if ucd_is_extended_pictographic_for(cp, profile) {
		return 4
	}
	if ucd_is_incb_consonant_for(cp, profile) {
		return 8
	}
	if ucd_is_incb_linker_for(cp, profile) {
		return 13
	}
	return 0
}

@[inline]
fn grapheme_prop_class(cp u32, profile UnicodeProfile, s1 &u8, s2 &u8) u8 {
	if cp < 0x20000 {
		if cp >= 0xac00 && cp <= 0xd7a3 {
			return if ((cp - 0xac00) % 28) == 0 { grapheme_cls_hlv } else { grapheme_cls_hlvt }
		}
		blk := unsafe { s1[cp >> 7] }
		return unsafe { s2[(int(blk) << 7) | int(cp & 0x7f)] }
	}
	if cp < 0xe0000 || cp > 0xe0fff {
		return 0
	}
	return grapheme_prop_class_high(cp, profile)
}

// next returns the next UAX #29 extended grapheme cluster or none when exhausted.
pub fn (mut it GraphemeIter) next() ?Grapheme {
	if !it.valid || it.pos >= it.len || it.ptr == unsafe { nil }
		|| (it.profile != .u16_0 && it.profile != .u18_0) {
		return none
	}
	start := it.pos
	ptr := it.ptr
	len := it.len
	b0 := unsafe { ptr[start] }
	// Zero-lookup ASCII fast path: printable ASCII breaks before any ASCII byte,
	// CR joins only LF (GB3), and Control/LF always break immediately (GB4).
	if b0 < 0x80 {
		if b0 >= 0x20 && b0 < 0x7f {
			if start + 1 >= len || unsafe { ptr[start + 1] } < 0x80 {
				it.pos = start + 1
				return Grapheme{
					start: start
					end:   start + 1
				}
			}
		} else if b0 == 0x0d {
			if start + 1 < len && unsafe { ptr[start + 1] } == 0x0a {
				it.pos = start + 2
				return Grapheme{
					start: start
					end:   start + 2
				}
			}
			it.pos = start + 1
			return Grapheme{
				start: start
				end:   start + 1
			}
		} else {
			it.pos = start + 1
			return Grapheme{
				start: start
				end:   start + 1
			}
		}
	}

	is_u18 := it.profile == .u18_0
	s1 := if is_u18 {
		unsafe { &u8(&grapheme_u18_stage1[0]) }
	} else {
		unsafe { &u8(&grapheme_u16_stage1[0]) }
	}
	s2 := unsafe { &u8(&grapheme_stage2[0]) }
	init_tbl := if is_u18 {
		unsafe { &u8(&grapheme_u18_init[0]) }
	} else {
		unsafe { &u8(&grapheme_u16_init[0]) }
	}
	dfa_tbl := if is_u18 {
		unsafe { &u8(&grapheme_u18_dfa[0]) }
	} else {
		unsafe { &u8(&grapheme_u16_dfa[0]) }
	}

	first_cp, first_n := utf8_decode_at(ptr, len, start)
	if first_n <= 0 {
		return none
	}
	mut cur_pos := start + first_n
	first_cls := grapheme_prop_class(first_cp, it.profile, s1, s2)
	mut state := unsafe { init_tbl[first_cls] }

	for cur_pos < len {
		nb := unsafe { ptr[cur_pos] }
		mut next_cls := u8(0)
		mut next_n := 1
		if nb < 0x80 {
			next_cls = unsafe { s2[(int(s1[0]) << 7) | int(nb)] }
		} else {
			next_cp, nn := utf8_decode_at(ptr, len, cur_pos)
			if nn <= 0 {
				break
			}
			next_n = nn
			next_cls = grapheme_prop_class(next_cp, it.profile, s1, s2)
		}
		trans := unsafe { dfa_tbl[(int(state) << 5) | int(next_cls)] }
		if (trans & 0x80) == 0 {
			break
		}
		state = trans & 0x7f
		cur_pos += next_n
	}

	it.pos = cur_pos
	return Grapheme{
		start: start
		end:   cur_pos
	}
}
