// Module text provides pinned Unicode text primitives (frozen 16.0.0 default and
// explicit 18.0.0 profile via override tables): strictly validated UTF-8 TextView,
// codepoint and UAX #29 extended grapheme cluster iteration, complete UAX #15
// normalization with ASCII and Quick_Check fast paths, and explicit Locale comparison.
module text

import base.errors
import kernels.bytes
import memory

pub const unicode_version = '16.0.0'

pub const err_invalid_policy = 30401
pub const err_invalid_limits = 30402
pub const err_uninitialized = 30403
pub const err_invalid_utf8 = 30404
pub const err_not_char_boundary = 30405
pub const err_out_of_bounds = 30406
pub const err_limit_exceeded = 30407
pub const err_buffer_too_small = 30408
pub const err_invalid_locale = 30409
pub const err_combining_run_exceeded = 30410

pub enum NormalizationForm {
	unset
	nfc
	nfd
	nfkc
	nfkd
}

pub enum CollationMode {
	unset
	codepoint_binary
	ascii_case_fold
	turkic_case_fold
}

pub struct TextLimits {
pub:
	max_output_bytes  u64
	max_combining_run int
}

// validate verifies that all TextLimits bounds are strictly positive.
pub fn (l TextLimits) validate() ! {
	if l.max_output_bytes == 0 || l.max_combining_run <= 0 {
		return errors.new_literal(err_invalid_limits, .invalid_input, 'text limits must be positive')
	}
}

// TextView is a non-owning view of strictly validated RFC 3629 UTF-8 bytes.
// Zero heap allocation; zero value has is_valid() == false.
pub struct TextView {
	ptr   &u8 = unsafe { nil }
	len   int
	valid bool
}

// view validates input as RFC 3629 UTF-8 and returns a borrowing TextView.
pub fn view(input string) !TextView {
	if input == '' {
		return TextView{
			ptr:   unsafe { nil }
			len:   0
			valid: true
		}
	}
	raw := unsafe { input.str.vbytes(input.len) }
	bytes.validate_utf8(raw) or {
		errors.destroy_error(err)
		return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid utf-8')
	}
	return TextView{
		ptr:   input.str
		len:   input.len
		valid: true
	}
}

// view_bytes validates input as RFC 3629 UTF-8 and returns a borrowing TextView.
pub fn view_bytes(input []u8) !TextView {
	if input.len == 0 {
		return TextView{
			ptr:   unsafe { nil }
			len:   0
			valid: true
		}
	}
	bytes.validate_utf8(input) or {
		errors.destroy_error(err)
		return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid utf-8')
	}
	return TextView{
		ptr:   unsafe { &u8(input.data) }
		len:   input.len
		valid: true
	}
}

// is_valid reports whether tv is an initialized, validated TextView.
pub fn (tv TextView) is_valid() bool {
	return tv.valid
}

// byte_len returns the UTF-8 byte length of tv, or 0 if uninitialized.
pub fn (tv TextView) byte_len() int {
	if !tv.valid {
		return 0
	}
	return tv.len
}

// codepoint_count returns the number of Unicode scalar values in tv.
pub fn (tv TextView) codepoint_count() int {
	if !tv.valid || tv.len == 0 || tv.ptr == unsafe { nil } {
		return 0
	}
	mut count := 0
	for i := 0; i < tv.len; i++ {
		b := unsafe { tv.ptr[i] }
		if (b & 0xc0) != 0x80 {
			count++
		}
	}
	return count
}

// is_char_boundary reports whether byte offset is on a UTF-8 codepoint boundary.
pub fn (tv TextView) is_char_boundary(offset int) bool {
	if !tv.valid || offset < 0 || offset > tv.len {
		return false
	}
	if offset == 0 || offset == tv.len {
		return true
	}
	b := unsafe { tv.ptr[offset] }
	return (b & 0xc0) != 0x80
}

// as_str returns a borrowed string view of tv.
pub fn (tv TextView) as_str() string {
	if !tv.valid || tv.len == 0 || tv.ptr == unsafe { nil } {
		return ''
	}
	return unsafe { tos(tv.ptr, tv.len) }
}

// as_bytes returns a borrowed []u8 view of tv.
pub fn (tv TextView) as_bytes() []u8 {
	if !tv.valid || tv.len == 0 || tv.ptr == unsafe { nil } {
		return []u8{}
	}
	return unsafe { tv.ptr.vbytes(tv.len) }
}

// slice_bytes returns a sub-view [start..end) on UTF-8 codepoint boundaries.
pub fn (tv TextView) slice_bytes(start int, end int) !TextView {
	if !tv.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'text view is uninitialized')
	}
	if start < 0 || end < start || end > tv.len {
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'slice bounds out of range')
	}
	if !tv.is_char_boundary(start) || !tv.is_char_boundary(end) {
		return errors.new_literal(err_not_char_boundary, .invalid_input, 'slice offset is not a utf-8 character boundary')
	}
	if start == end {
		return TextView{
			ptr:   unsafe { nil }
			len:   0
			valid: true
		}
	}
	return TextView{
		ptr:   unsafe { tv.ptr + start }
		len:   end - start
		valid: true
	}
}

// find returns the exact UTF-8 byte offset of needle in tv, or none.
pub fn (tv TextView) find(needle TextView) ?int {
	if !tv.valid || !needle.valid {
		return none
	}
	if needle.len == 0 {
		return 0
	}
	if needle.len > tv.len || tv.ptr == unsafe { nil } || needle.ptr == unsafe { nil } {
		return none
	}
	first := unsafe { needle.ptr[0] }
	needle_bytes := needle.as_bytes()
	limit := tv.len - needle.len
	mut pos := 0
	for pos <= limit {
		rem := unsafe { (tv.ptr + pos).vbytes(limit - pos + 1) }
		rel := bytes.find(rem, first) or { return none }
		idx := pos + rel
		if needle.len == 1 {
			return idx
		}
		cand := unsafe { (tv.ptr + idx).vbytes(needle.len) }
		if bytes.equal_bytes(cand, needle_bytes) {
			return idx
		}
		pos = idx + 1
	}
	return none
}

// codepoints returns an iterator over Unicode scalar values and their byte spans.
pub fn (tv TextView) codepoints() CodepointIter {
	return CodepointIter{
		ptr:   tv.ptr
		len:   tv.len
		valid: tv.valid
		pos:   0
	}
}

// graphemes returns an iterator over UAX #29 extended grapheme clusters using the frozen 16.0.0 profile.
pub fn (tv TextView) graphemes() GraphemeIter {
	return GraphemeIter{
		ptr:     tv.ptr
		len:     tv.len
		valid:   tv.valid
		profile: .u16_0
		pos:     0
	}
}

// graphemes_with_profile returns an iterator over UAX #29 extended grapheme clusters
// under the explicitly selected UnicodeProfile. Fails closed on uninitialized view or .unset profile.
pub fn (tv TextView) graphemes_with_profile(profile UnicodeProfile) !GraphemeIter {
	if !tv.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'text view is uninitialized')
	}
	profile.validate()!
	return GraphemeIter{
		ptr:     tv.ptr
		len:     tv.len
		valid:   true
		profile: profile
		pos:     0
	}
}

// OwnedText is a single-owner heap-backed UTF-8 buffer returned by normalize.
// Call destroy() once owned use ends (idempotent under -gc none).
pub struct OwnedText {
mut:
	buf   []u8
	valid bool
}

// as_view returns a non-owning TextView borrowing t's buffer.
pub fn (t OwnedText) as_view() !TextView {
	if !t.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'owned text is uninitialized')
	}
	if t.buf.len == 0 {
		return TextView{
			ptr:   unsafe { nil }
			len:   0
			valid: true
		}
	}
	return TextView{
		ptr:   unsafe { &u8(t.buf.data) }
		len:   t.buf.len
		valid: true
	}
}

// as_str returns a borrowed string view of t's buffer.
pub fn (t OwnedText) as_str() string {
	if !t.valid || t.buf.len == 0 {
		return ''
	}
	return unsafe { tos(&u8(t.buf.data), t.buf.len) }
}

// as_bytes returns a borrowed []u8 view of t's buffer.
pub fn (t OwnedText) as_bytes() []u8 {
	if !t.valid || t.buf.len == 0 {
		return []u8{}
	}
	return unsafe { (&u8(t.buf.data)).vbytes(t.buf.len) }
}

// destroy zeroizes and frees t's owned buffer. Strictly idempotent.
pub fn (mut t OwnedText) destroy() {
	if !t.valid {
		return
	}
	t.valid = false
	if t.buf.len > 0 {
		memory.zeroize_bytes(mut t.buf)
	}
	unsafe {
		t.buf.free()
	}
	t.buf = []u8{}
}
