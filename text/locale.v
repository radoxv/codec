module text

import base.errors

// Locale is a zero-heap-allocation value type holding a validated BCP 47 tag.
pub struct Locale {
	tag_buf  [32]u8
	tag_len  u8
	lang_len u8
	valid    bool
}

@[inline]
fn is_ascii_alpha(b u8) bool {
	return (b >= `a` && b <= `z`) || (b >= `A` && b <= `Z`)
}

@[inline]
fn is_ascii_digit(b u8) bool {
	return b >= `0` && b <= `9`
}

@[inline]
fn ascii_lower_byte(b u8) u8 {
	if b >= `A` && b <= `Z` {
		return b + 32
	}
	return b
}

// parse_locale validates a BCP 47 tag (language[-Script][-REGION]) and returns a Locale value.
pub fn parse_locale(tag string) !Locale {
	if tag == '' || tag.len > 32 {
		return errors.new_literal(err_invalid_locale, .invalid_input, 'invalid bcp-47 locale tag')
	}
	// Find subtag boundaries without heap allocation (max 3 subtags: lang[-script][-region])
	mut s0_end := 0
	for s0_end < tag.len && tag[s0_end] != `-` {
		if !is_ascii_alpha(tag[s0_end]) {
			return errors.new_literal(err_invalid_locale, .invalid_input, 'invalid bcp-47 language subtag')
		}
		s0_end++
	}
	if s0_end < 2 || s0_end > 3 {
		return errors.new_literal(err_invalid_locale, .invalid_input, 'invalid bcp-47 language subtag length')
	}

	mut has_script := false
	mut pos := s0_end
	if pos < tag.len {
		pos++ // skip '-'
		if pos >= tag.len {
			return errors.new_literal(err_invalid_locale, .invalid_input, 'trailing hyphen in bcp-47 tag')
		}
		mut sub_start := pos
		for pos < tag.len && tag[pos] != `-` {
			pos++
		}
		sub_len := pos - sub_start
		if sub_len == 4 {
			// Script subtag: 4 ASCII letters
			for i := sub_start; i < pos; i++ {
				if !is_ascii_alpha(tag[i]) {
					return errors.new_literal(err_invalid_locale, .invalid_input, 'invalid bcp-47 script subtag')
				}
			}
			has_script = true
		} else if sub_len == 2 {
			// Region subtag: 2 ASCII letters
			if !is_ascii_alpha(tag[sub_start]) || !is_ascii_alpha(tag[sub_start + 1]) {
				return errors.new_literal(err_invalid_locale, .invalid_input, 'invalid bcp-47 region subtag')
			}
		} else if sub_len == 3 {
			// Region subtag: 3 ASCII digits
			for i := sub_start; i < pos; i++ {
				if !is_ascii_digit(tag[i]) {
					return errors.new_literal(err_invalid_locale, .invalid_input, 'invalid bcp-47 numeric region subtag')
				}
			}
		} else {
			return errors.new_literal(err_invalid_locale, .invalid_input, 'invalid bcp-47 subtag length')
		}

		if pos < tag.len {
			if !has_script {
				return errors.new_literal(err_invalid_locale, .invalid_input, 'unexpected extra bcp-47 subtag')
			}
			pos++ // skip '-'
			if pos >= tag.len {
				return errors.new_literal(err_invalid_locale, .invalid_input, 'trailing hyphen in bcp-47 tag')
			}
			sub2_start := pos
			for pos < tag.len && tag[pos] != `-` {
				pos++
			}
			if pos < tag.len {
				return errors.new_literal(err_invalid_locale, .invalid_input, 'unexpected extra bcp-47 subtag')
			}
			sub2_len := pos - sub2_start
			if sub2_len == 2 {
				if !is_ascii_alpha(tag[sub2_start]) || !is_ascii_alpha(tag[sub2_start + 1]) {
					return errors.new_literal(err_invalid_locale, .invalid_input, 'invalid bcp-47 region subtag')
				}
			} else if sub2_len == 3 {
				for i := sub2_start; i < pos; i++ {
					if !is_ascii_digit(tag[i]) {
						return errors.new_literal(err_invalid_locale, .invalid_input, 'invalid bcp-47 numeric region subtag')
					}
				}
			} else {
				return errors.new_literal(err_invalid_locale, .invalid_input, 'invalid bcp-47 region subtag length')
			}
		}
	}

	mut buf := [32]u8{}
	for i := 0; i < tag.len; i++ {
		buf[i] = if i < s0_end { ascii_lower_byte(tag[i]) } else { tag[i] }
	}
	return Locale{
		tag_buf:  buf
		tag_len:  u8(tag.len)
		lang_len: u8(s0_end)
		valid:    true
	}
}

// is_valid reports whether l is a validated Locale.
pub fn (l Locale) is_valid() bool {
	return l.valid
}

// tag returns the validated BCP 47 tag.
pub fn (l Locale) tag() string {
	if !l.valid || l.tag_len == 0 {
		return ''
	}
	return unsafe { tos(&u8(&l.tag_buf[0]), int(l.tag_len)).clone() }
}

// language returns the lowercase primary language subtag (e.g. 'tr', 'az', 'en').
pub fn (l Locale) language() string {
	if !l.valid || l.lang_len == 0 {
		return ''
	}
	return unsafe { tos(&u8(&l.tag_buf[0]), int(l.lang_len)).clone() }
}

// is_language reports whether l's primary language subtag equals lang (ASCII case-insensitive)
// without heap allocation.
pub fn (l Locale) is_language(lang string) bool {
	if !l.valid || lang.len != int(l.lang_len) {
		return false
	}
	for i := 0; i < lang.len; i++ {
		if l.tag_buf[i] != ascii_lower_byte(lang[i]) {
			return false
		}
	}
	return true
}

@[inline]
fn (l Locale) is_turkic() bool {
	if l.lang_len != 2 {
		return false
	}
	return (l.tag_buf[0] == `t` && l.tag_buf[1] == `r`)
		|| (l.tag_buf[0] == `a` && l.tag_buf[1] == `z`)
}

@[inline]
fn turkic_fold_cp(cp u32) u32 {
	if cp == `I` {
		return 0x0131 // dotless ı
	}
	if cp == 0x0130 {
		return `i` // İ -> i
	}
	if cp >= `A` && cp <= `Z` {
		return cp + 32
	}
	return cp
}

// compare compares a and b under the explicit CollationMode, returning -1, 0, or 1.
// Visually confusable codepoints across scripts are never treated as equal.
pub fn (l Locale) compare(a TextView, b TextView, mode CollationMode) !int {
	if !l.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'locale is uninitialized')
	}
	if !a.is_valid() || !b.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'text view is uninitialized')
	}
	if mode == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'collation mode must not be unset')
	}
	if mode == .turkic_case_fold && !l.is_turkic() {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'turkic_case_fold requires tr or az locale')
	}

	if mode == .codepoint_binary {
		ab := a.as_bytes()
		bb := b.as_bytes()
		min_len := if ab.len < bb.len { ab.len } else { bb.len }
		for i := 0; i < min_len; i++ {
			if ab[i] < bb[i] {
				return -1
			}
			if ab[i] > bb[i] {
				return 1
			}
		}
		if ab.len < bb.len {
			return -1
		}
		if ab.len > bb.len {
			return 1
		}
		return 0
	}

	if mode == .ascii_case_fold {
		ab := a.as_bytes()
		bb := b.as_bytes()
		min_len := if ab.len < bb.len { ab.len } else { bb.len }
		for i := 0; i < min_len; i++ {
			fa := ascii_lower_byte(ab[i])
			fb := ascii_lower_byte(bb[i])
			if fa < fb {
				return -1
			}
			if fa > fb {
				return 1
			}
		}
		if ab.len < bb.len {
			return -1
		}
		if ab.len > bb.len {
			return 1
		}
		return 0
	}

	// .turkic_case_fold
	mut ita := a.codepoints()
	mut itb := b.codepoints()
	for {
		sa := ita.next()
		sb := itb.next()
		if sa == none && sb == none {
			return 0
		}
		if sa == none {
			return -1
		}
		if sb == none {
			return 1
		}
		fa := turkic_fold_cp(sa.cp)
		fb := turkic_fold_cp(sb.cp)
		if fa < fb {
			return -1
		}
		if fa > fb {
			return 1
		}
	}
	return 0
}
