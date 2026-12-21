module json

import base.errors
import kernels.bytes
import math
import strconv

enum EncState {
	root_empty
	root_done
	obj_first_or_end
	obj_value
	obj_comma_or_end
	arr_first_or_end
	arr_comma_or_end
}

// Encoder is a 0-heap bounded, error-atomic RFC 8259 JSON writer into a caller-supplied []u8.
pub struct Encoder {
	limits JsonLimits
	esc    EscapePolicy
mut:
	dst          []u8
	pos          int
	depth        int
	token_count  int
	state        EncState
	s0           u64
	s1           u64
	s2           u64
	s3           u64
	initialized  bool
	finished     bool
	measure_only bool
}

// OwnedEncoder owns its output []u8 buffer; call destroy() idempotently under -gc none.
pub struct OwnedEncoder {
mut:
	buf         []u8
	enc         Encoder
	initialized bool
}

@[inline]
fn hex_lower_digit(n u8) u8 {
	return if n < 10 { `0` + n } else { `a` + (n - 10) }
}

fn (e &Encoder) stack_is_object(d int) bool {
	word := d >> 6
	bit := u64(1) << u64(d & 63)
	val := match word {
		0 { e.s0 }
		1 { e.s1 }
		2 { e.s2 }
		else { e.s3 }
	}
	return (val & bit) != 0
}

fn (mut e Encoder) set_stack_kind(d int, is_obj bool) {
	word := d >> 6
	bit := u64(1) << u64(d & 63)
	match word {
		0 {
			if is_obj {
				e.s0 |= bit
			} else {
				e.s0 &= ~bit
			}
		}
		1 {
			if is_obj {
				e.s1 |= bit
			} else {
				e.s1 &= ~bit
			}
		}
		2 {
			if is_obj {
				e.s2 |= bit
			} else {
				e.s2 &= ~bit
			}
		}
		else {
			if is_obj {
				e.s3 |= bit
			} else {
				e.s3 &= ~bit
			}
		}
	}
}

fn (e &Encoder) can_write_value() bool {
	return e.state == .root_empty || e.state == .obj_value || e.state == .arr_first_or_end
		|| e.state == .arr_comma_or_end
}

fn (e &Encoder) after_value_state() EncState {
	if e.depth == 0 {
		return .root_done
	}
	if e.stack_is_object(e.depth - 1) {
		return .obj_comma_or_end
	}
	return .arr_comma_or_end
}

fn (e &Encoder) check_write_room(needed int) ! {
	if !e.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json encoder')
	}
	if e.finished {
		return errors.new_literal(err_syntax, .corrupt, 'encoder already finished')
	}
	if e.token_count >= e.limits.max_tokens {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
	}
	if u64(e.pos + needed) > e.limits.max_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'encoded json exceeds max_bytes')
	}
	if !e.measure_only && e.pos + needed > e.dst.len {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small')
	}
}

fn escaped_utf8_len(src []u8, esc EscapePolicy) int {
	mut n := 0
	mut i := 0
	for i < src.len {
		b := src[i]
		if b < 0x80 {
			if b == `"` || b == `\\` || b == 0x08 || b == 0x0c || b == 0x0a || b == 0x0d
				|| b == 0x09 {
				n += 2
			} else if b < 0x20 {
				n += 6
			} else {
				n++
			}
			i++
		} else if esc == .minimal {
			n++
			i++
		} else {
			mut cp := u32(0)
			mut step := 1
			if (b & 0xe0) == 0xc0 && src.len - i >= 2 {
				cp = (u32(b & 0x1f) << 6) | u32(src[i + 1] & 0x3f)
				step = 2
			} else if (b & 0xf0) == 0xe0 && src.len - i >= 3 {
				cp = (u32(b & 0x0f) << 12) | (u32(src[i + 1] & 0x3f) << 6) | u32(src[i + 2] & 0x3f)
				step = 3
			} else if (b & 0xf8) == 0xf0 && src.len - i >= 4 {
				cp = (u32(b & 0x07) << 18) | (u32(src[i + 1] & 0x3f) << 12) | (u32(src[i + 2] & 0x3f) << 6) | u32(src[i + 3] & 0x3f)
				step = 4
			}
			if cp >= 0x10000 {
				n += 12
			} else {
				n += 6
			}
			i += step
		}
	}
	return n
}

fn write_u16_escape(mut dst []u8, pos int, v u32) {
	dst[pos] = `\\`
	dst[pos + 1] = `u`
	dst[pos + 2] = hex_lower_digit(u8((v >> 12) & 0xf))
	dst[pos + 3] = hex_lower_digit(u8((v >> 8) & 0xf))
	dst[pos + 4] = hex_lower_digit(u8((v >> 4) & 0xf))
	dst[pos + 5] = hex_lower_digit(u8(v & 0xf))
}

fn write_escaped_utf8(mut dst []u8, start_pos int, src []u8, esc EscapePolicy) int {
	mut p := start_pos
	mut i := 0
	for i < src.len {
		b := src[i]
		if b < 0x80 {
			match b {
				`"` {
					dst[p] = `\\`
					dst[p + 1] = `"`
					p += 2
				}
				`\\` {
					dst[p] = `\\`
					dst[p + 1] = `\\`
					p += 2
				}
				0x08 {
					dst[p] = `\\`
					dst[p + 1] = `b`
					p += 2
				}
				0x0c {
					dst[p] = `\\`
					dst[p + 1] = `f`
					p += 2
				}
				0x0a {
					dst[p] = `\\`
					dst[p + 1] = `n`
					p += 2
				}
				0x0d {
					dst[p] = `\\`
					dst[p + 1] = `r`
					p += 2
				}
				0x09 {
					dst[p] = `\\`
					dst[p + 1] = `t`
					p += 2
				}
				else {
					if b < 0x20 {
						write_u16_escape(mut dst, p, u32(b))
						p += 6
					} else {
						dst[p] = b
						p++
					}
				}
			}
			i++
		} else if esc == .minimal {
			dst[p] = b
			p++
			i++
		} else {
			mut cp := u32(0)
			mut step := 1
			if (b & 0xe0) == 0xc0 && src.len - i >= 2 {
				cp = (u32(b & 0x1f) << 6) | u32(src[i + 1] & 0x3f)
				step = 2
			} else if (b & 0xf0) == 0xe0 && src.len - i >= 3 {
				cp = (u32(b & 0x0f) << 12) | (u32(src[i + 1] & 0x3f) << 6) | u32(src[i + 2] & 0x3f)
				step = 3
			} else if (b & 0xf8) == 0xf0 && src.len - i >= 4 {
				cp = (u32(b & 0x07) << 18) | (u32(src[i + 1] & 0x3f) << 12) | (u32(src[i + 2] & 0x3f) << 6) | u32(src[i + 3] & 0x3f)
				step = 4
			}
			if cp >= 0x10000 {
				adj := cp - u32(0x10000)
				hi := u32(0xd800) + (adj >> 10)
				lo := u32(0xdc00) + (adj & u32(0x3ff))
				write_u16_escape(mut dst, p, hi)
				write_u16_escape(mut dst, p + 6, lo)
				p += 12
			} else {
				write_u16_escape(mut dst, p, cp)
				p += 6
			}
			i += step
		}
	}
	return p - start_pos
}

// new_encoder_into creates a 0-heap Encoder writing into dst.
pub fn new_encoder_into(mut dst []u8, limits JsonLimits, esc EscapePolicy) !Encoder {
	limits.validate()!
	if esc == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'escape policy cannot be unset')
	}
	return Encoder{
		limits:      limits
		esc:         esc
		dst:         dst
		state:       .root_empty
		initialized: true
	}
}

// new_encoder creates a single-owner OwnedEncoder with a heap buffer of capacity bytes.
pub fn new_encoder(capacity int, limits JsonLimits, esc EscapePolicy) !OwnedEncoder {
	limits.validate()!
	if esc == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'escape policy cannot be unset')
	}
	if capacity <= 0 {
		return errors.new_literal(err_invalid_limits, .invalid_input, 'encoder capacity must be > 0')
	}
	mut buf := []u8{len: capacity}
	enc := Encoder{
		limits:      limits
		esc:         esc
		dst:         buf
		state:       .root_empty
		initialized: true
	}
	return OwnedEncoder{
		buf:         buf
		enc:         enc
		initialized: true
	}
}

// begin_object starts a JSON object.
pub fn (mut e Encoder) begin_object() ! {
	if !e.can_write_value() {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected begin_object in current encoder state')
	}
	if e.depth + 1 > e.limits.max_depth || e.depth + 1 > max_supported_depth {
		return errors.new_literal(err_depth_exceeded, .limit_exceeded, 'json encoding depth exceeded')
	}
	has_comma := e.state == .arr_comma_or_end
	needed := if has_comma { 2 } else { 1 }
	e.check_write_room(needed)!
	if e.measure_only {
		e.pos += needed
	} else {
		if has_comma {
			e.dst[e.pos] = `,`
			e.pos++
		}
		e.dst[e.pos] = `{`
		e.pos++
	}
	e.set_stack_kind(e.depth, true)
	e.depth++
	e.state = .obj_first_or_end
	e.token_count++
}

// end_object closes the current JSON object.
pub fn (mut e Encoder) end_object() ! {
	if !e.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json encoder')
	}
	if e.state != .obj_first_or_end && e.state != .obj_comma_or_end {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected end_object in current encoder state')
	}
	e.check_write_room(1)!
	if e.measure_only {
		e.pos++
	} else {
		e.dst[e.pos] = `}`
		e.pos++
	}
	e.depth--
	e.state = e.after_value_state()
	e.token_count++
}

// begin_array starts a JSON array.
pub fn (mut e Encoder) begin_array() ! {
	if !e.can_write_value() {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected begin_array in current encoder state')
	}
	if e.depth + 1 > e.limits.max_depth || e.depth + 1 > max_supported_depth {
		return errors.new_literal(err_depth_exceeded, .limit_exceeded, 'json encoding depth exceeded')
	}
	has_comma := e.state == .arr_comma_or_end
	needed := if has_comma { 2 } else { 1 }
	e.check_write_room(needed)!
	if e.measure_only {
		e.pos += needed
	} else {
		if has_comma {
			e.dst[e.pos] = `,`
			e.pos++
		}
		e.dst[e.pos] = `[`
		e.pos++
	}
	e.set_stack_kind(e.depth, false)
	e.depth++
	e.state = .arr_first_or_end
	e.token_count++
}

// end_array closes the current JSON array.
pub fn (mut e Encoder) end_array() ! {
	if !e.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json encoder')
	}
	if e.state != .arr_first_or_end && e.state != .arr_comma_or_end {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected end_array in current encoder state')
	}
	e.check_write_room(1)!
	if e.measure_only {
		e.pos++
	} else {
		e.dst[e.pos] = `]`
		e.pos++
	}
	e.depth--
	e.state = e.after_value_state()
	e.token_count++
}

// write_key writes an escaped object key and colon separator.
pub fn (mut e Encoder) write_key(k string) ! {
	if !e.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json encoder')
	}
	if e.state != .obj_first_or_end && e.state != .obj_comma_or_end {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected write_key in current encoder state')
	}
	if u64(k.len) > e.limits.max_string_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'key exceeds max_string_bytes')
	}
	k_bytes := if k != '' { unsafe { k.str.vbytes(k.len) } } else { []u8{} }
	bytes.validate_utf8(k_bytes) or {
		errors.destroy_error(err)
		return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid utf-8 in key')
	}
	has_comma := e.state == .obj_comma_or_end
	esc_len := escaped_utf8_len(k_bytes, e.esc)
	needed := (if has_comma { 1 } else { 0 }) + 1 + esc_len + 2
	e.check_write_room(needed)!
	if e.measure_only {
		e.pos += needed
	} else {
		if has_comma {
			e.dst[e.pos] = `,`
			e.pos++
		}
		e.dst[e.pos] = `"`
		e.pos++
		e.pos += write_escaped_utf8(mut e.dst, e.pos, k_bytes, e.esc)
		e.dst[e.pos] = `"`
		e.pos++
		e.dst[e.pos] = `:`
		e.pos++
	}
	e.state = .obj_value
	e.token_count++
}

// write_string writes a JSON string value.
pub fn (mut e Encoder) write_string(s string) ! {
	if !e.can_write_value() {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected write_string in current encoder state')
	}
	if u64(s.len) > e.limits.max_string_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string exceeds max_string_bytes')
	}
	s_bytes := if s != '' { unsafe { s.str.vbytes(s.len) } } else { []u8{} }
	bytes.validate_utf8(s_bytes) or {
		errors.destroy_error(err)
		return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid utf-8 in string')
	}
	has_comma := e.state == .arr_comma_or_end
	esc_len := escaped_utf8_len(s_bytes, e.esc)
	needed := (if has_comma { 1 } else { 0 }) + 1 + esc_len + 1
	e.check_write_room(needed)!
	if e.measure_only {
		e.pos += needed
	} else {
		if has_comma {
			e.dst[e.pos] = `,`
			e.pos++
		}
		e.dst[e.pos] = `"`
		e.pos++
		e.pos += write_escaped_utf8(mut e.dst, e.pos, s_bytes, e.esc)
		e.dst[e.pos] = `"`
		e.pos++
	}
	e.state = e.after_value_state()
	e.token_count++
}

fn format_u64_stack(v u64, mut buf [32]u8) int {
	if v == 0 {
		buf[0] = `0`
		return 1
	}
	mut tmp := [32]u8{}
	mut len := 0
	mut cur := v
	for cur > 0 {
		tmp[len] = `0` + u8(cur % 10)
		len++
		cur /= 10
	}
	for i := 0; i < len; i++ {
		buf[i] = tmp[len - 1 - i]
	}
	return len
}

fn (mut e Encoder) write_raw_scalar(raw []u8) ! {
	if !e.can_write_value() {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected value in current encoder state')
	}
	has_comma := e.state == .arr_comma_or_end
	needed := (if has_comma { 1 } else { 0 }) + raw.len
	e.check_write_room(needed)!
	if e.measure_only {
		e.pos += needed
	} else {
		if has_comma {
			e.dst[e.pos] = `,`
			e.pos++
		}
		for i := 0; i < raw.len; i++ {
			e.dst[e.pos + i] = raw[i]
		}
		e.pos += raw.len
	}
	e.state = e.after_value_state()
	e.token_count++
}

// write_i64 writes a signed 64-bit integer value.
pub fn (mut e Encoder) write_i64(v i64) ! {
	if !e.can_write_value() {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected write_i64 in current encoder state')
	}
	mut buf := [32]u8{}
	mut n := 0
	if v < 0 {
		buf[0] = `-`
		mag := if v == i64(-9223372036854775807 - 1) {
			u64(9223372036854775808)
		} else {
			u64(-v)
		}
		mut tmp := [32]u8{}
		dn := format_u64_stack(mag, mut tmp)
		for i := 0; i < dn; i++ {
			buf[1 + i] = tmp[i]
		}
		n = 1 + dn
	} else {
		n = format_u64_stack(u64(v), mut buf)
	}
	e.write_raw_scalar(unsafe { (&u8(&buf[0])).vbytes(n) })!
}

// write_u64 writes an unsigned 64-bit integer value.
pub fn (mut e Encoder) write_u64(v u64) ! {
	if !e.can_write_value() {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected write_u64 in current encoder state')
	}
	mut buf := [32]u8{}
	n := format_u64_stack(v, mut buf)
	e.write_raw_scalar(unsafe { (&u8(&buf[0])).vbytes(n) })!
}

// write_f64 writes a finite IEEE 754 float64, rejecting NaN and Inf with err_non_finite_float.
// Serialization uses pinned vlib `strconv.f64_to_str_l`, which formats fixed-point decimal
// (expanding exponents to up to ~309 integer / ~324 fractional digits, allocating `exp + 32`
// temporary bytes freed before returning under `-gc none`). It is not shortest-scientific or
// RFC 8785 (JCS) canonical formatting; ensure `dst` and `JsonLimits.max_bytes` accommodate
// extreme magnitudes such as `1e308` or `5e-324`.
// Round-trip via `JsonView.as_f64()` preserves IEEE 754 bit patterns (including `-0.0` and
// `5e-324`) for the tested cases, subject to pinned `vlib/strconv.f64_to_str_l` behavior
// (shortest decimal for normal values with `n_digit = 18`, exact-value rounding for
// subnormals exceeding 19 decimal digits).
pub fn (mut e Encoder) write_f64(v f64) ! {
	if math.is_nan(v) || math.is_inf(v, 0) {
		return errors.new_literal(err_non_finite_float, .invalid_input, 'non-finite float cannot be encoded in json')
	}
	if !e.can_write_value() {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected write_f64 in current encoder state')
	}
	s := strconv.f64_to_str_l(v)
	defer {
		if s.len > 0 {
			unsafe { s.free() }
		}
	}
	e.write_raw_scalar(unsafe { s.str.vbytes(s.len) })!
}

// write_bool writes `true` or `false`.
pub fn (mut e Encoder) write_bool(v bool) ! {
	if v {
		mut buf := [4]u8{}
		buf[0] = `t`
		buf[1] = `r`
		buf[2] = `u`
		buf[3] = `e`
		e.write_raw_scalar(unsafe { (&u8(&buf[0])).vbytes(4) })!
	} else {
		mut buf := [5]u8{}
		buf[0] = `f`
		buf[1] = `a`
		buf[2] = `l`
		buf[3] = `s`
		buf[4] = `e`
		e.write_raw_scalar(unsafe { (&u8(&buf[0])).vbytes(5) })!
	}
}

// write_null writes `null`.
pub fn (mut e Encoder) write_null() ! {
	mut buf := [4]u8{}
	buf[0] = `n`
	buf[1] = `u`
	buf[2] = `l`
	buf[3] = `l`
	e.write_raw_scalar(unsafe { (&u8(&buf[0])).vbytes(4) })!
}

// finish validates that the root JSON value is complete and balanced.
pub fn (mut e Encoder) finish() ! {
	if !e.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json encoder')
	}
	if e.state != .root_done || e.depth != 0 {
		return errors.new_literal(err_syntax, .corrupt, 'incomplete json value at finish')
	}
	e.finished = true
}

// bytes_view returns a borrowed slice of the written JSON bytes.
pub fn (e &Encoder) bytes_view() []u8 {
	if !e.initialized {
		return []u8{}
	}
	return e.dst[0..e.pos]
}

// written_len returns the number of bytes written so far.
pub fn (e &Encoder) written_len() int {
	return e.pos
}

// begin_object starts a JSON object on OwnedEncoder.
pub fn (mut o OwnedEncoder) begin_object() ! {
	o.enc.begin_object()!
}

// end_object closes the current JSON object on OwnedEncoder.
pub fn (mut o OwnedEncoder) end_object() ! {
	o.enc.end_object()!
}

// begin_array starts a JSON array on OwnedEncoder.
pub fn (mut o OwnedEncoder) begin_array() ! {
	o.enc.begin_array()!
}

// end_array closes the current JSON array on OwnedEncoder.
pub fn (mut o OwnedEncoder) end_array() ! {
	o.enc.end_array()!
}

// write_key writes an escaped object key and colon separator on OwnedEncoder.
pub fn (mut o OwnedEncoder) write_key(k string) ! {
	o.enc.write_key(k)!
}

// write_string writes a JSON string value on OwnedEncoder.
pub fn (mut o OwnedEncoder) write_string(s string) ! {
	o.enc.write_string(s)!
}

// write_i64 writes a signed 64-bit integer value on OwnedEncoder.
pub fn (mut o OwnedEncoder) write_i64(v i64) ! {
	o.enc.write_i64(v)!
}

// write_u64 writes an unsigned 64-bit integer value on OwnedEncoder.
pub fn (mut o OwnedEncoder) write_u64(v u64) ! {
	o.enc.write_u64(v)!
}

// write_f64 writes a finite IEEE 754 float64 on OwnedEncoder.
pub fn (mut o OwnedEncoder) write_f64(v f64) ! {
	o.enc.write_f64(v)!
}

// write_bool writes a boolean value on OwnedEncoder.
pub fn (mut o OwnedEncoder) write_bool(v bool) ! {
	o.enc.write_bool(v)!
}

// write_null writes `null` on OwnedEncoder.
pub fn (mut o OwnedEncoder) write_null() ! {
	o.enc.write_null()!
}

// finish validates that the root JSON value is complete on OwnedEncoder.
pub fn (mut o OwnedEncoder) finish() ! {
	o.enc.finish()!
}

// bytes_view returns a borrowed slice of the written JSON bytes on OwnedEncoder.
pub fn (o &OwnedEncoder) bytes_view() []u8 {
	return o.enc.bytes_view()
}

// written_len returns the number of bytes written so far on OwnedEncoder.
pub fn (o &OwnedEncoder) written_len() int {
	return o.enc.written_len()
}

// destroy releases OwnedEncoder's heap buffer idempotently under -gc none.
pub fn (mut o OwnedEncoder) destroy() {
	if o.buf.cap > 0 {
		unsafe { o.buf.free() }
	}
	o = OwnedEncoder{}
}

fn (mut e Encoder) write_unescaped_slice_as_key(input []u8, ks int, ke int) ! {
	s := ks + 1
	end := ke - 1
	n := decoded_string_len(input, s, end)
	if u64(n) > e.limits.max_string_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'key exceeds max_string_bytes')
	}
	if !has_backslash(input, s, end) {
		raw := borrowed_subslice(input, s, end)
		k_str := if raw.len > 0 { unsafe { tos(raw.data, raw.len) } } else { '' }
		e.write_key(k_str)!
		return
	}
	mut buf := []u8{len: n}
	defer {
		if buf.cap > 0 {
			unsafe { buf.free() }
		}
	}
	_ = write_unescaped_into(input, s, end, mut buf, 0)
	k_str := if n > 0 { unsafe { tos(buf.data, n) } } else { '' }
	e.write_key(k_str)!
}

fn (mut e Encoder) write_unescaped_slice_as_string(input []u8, start int, end_pos int) ! {
	s := start + 1
	end := end_pos - 1
	n := decoded_string_len(input, s, end)
	if u64(n) > e.limits.max_string_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string exceeds max_string_bytes')
	}
	if !has_backslash(input, s, end) {
		raw := borrowed_subslice(input, s, end)
		v_str := if raw.len > 0 { unsafe { tos(raw.data, raw.len) } } else { '' }
		e.write_string(v_str)!
		return
	}
	mut buf := []u8{len: n}
	defer {
		if buf.cap > 0 {
			unsafe { buf.free() }
		}
	}
	_ = write_unescaped_into(input, s, end, mut buf, 0)
	v_str := if n > 0 { unsafe { tos(buf.data, n) } } else { '' }
	e.write_string(v_str)!
}

fn sift_down_member_indices(input []u8, nodes []TapeNode, mut indices []int, start int, end int) {
	mut root := start
	for root * 2 + 1 <= end {
		child := root * 2 + 1
		mut swap := root
		if compare_unescaped_keys(input, nodes[indices[swap]].key_start, nodes[indices[swap]].key_end,
			nodes[indices[child]].key_start, nodes[indices[child]].key_end) < 0 {
			swap = child
		}
		if child + 1 <= end
			&& compare_unescaped_keys(input, nodes[indices[swap]].key_start, nodes[indices[swap]].key_end, nodes[indices[child + 1]].key_start, nodes[indices[child + 1]].key_end) < 0 {
			swap = child + 1
		}
		if swap == root {
			return
		}
		tmp := indices[root]
		indices[root] = indices[swap]
		indices[swap] = tmp
		root = swap
	}
}

fn sort_member_indices(input []u8, nodes []TapeNode, mut indices []int) {
	n := indices.len
	if n <= 1 {
		return
	}
	mut start := (n - 2) / 2
	for start >= 0 {
		sift_down_member_indices(input, nodes, mut indices, start, n - 1)
		start--
	}
	mut end := n - 1
	for end > 0 {
		tmp := indices[end]
		indices[end] = indices[0]
		indices[0] = tmp
		end--
		sift_down_member_indices(input, nodes, mut indices, 0, end)
	}
}

fn encode_node_recursive(mut e Encoder, input []u8, nodes []TapeNode, idx int, key_order KeyOrderPolicy) ! {
	node := nodes[idx]
	match node.kind {
		.null_val {
			e.write_null()!
		}
		.bool_val {
			e.write_bool(input[node.start] == `t`)!
		}
		.number_val {
			e.write_raw_scalar(borrowed_subslice(input, node.start, node.end))!
		}
		.string_val {
			e.write_unescaped_slice_as_string(input, node.start, node.end)!
		}
		.array_val {
			e.begin_array()!
			mut c := idx + 1
			for c < node.skip_next {
				encode_node_recursive(mut e, input, nodes, c, key_order)!
				c = nodes[c].skip_next
			}
			e.end_array()!
		}
		.object_val {
			e.begin_object()!
			if key_order == .preserve {
				mut c := idx + 1
				for c < node.skip_next {
					child := nodes[c]
					if !child.superseded {
						e.write_unescaped_slice_as_key(input, child.key_start, child.key_end)!
						encode_node_recursive(mut e, input, nodes, c, key_order)!
					}
					c = child.skip_next
				}
			} else {
				mut indices := []int{cap: node.count}
				defer {
					if indices.cap > 0 {
						unsafe { indices.free() }
					}
				}
				mut c := idx + 1
				for c < node.skip_next {
					child := nodes[c]
					if !child.superseded {
						indices << c
					}
					c = child.skip_next
				}
				sort_member_indices(input, nodes, mut indices)
				for m_idx in indices {
					child := nodes[m_idx]
					e.write_unescaped_slice_as_key(input, child.key_start, child.key_end)!
					encode_node_recursive(mut e, input, nodes, m_idx, key_order)!
				}
			}
			e.end_object()!
		}
		.unset {
			return errors.new_literal(err_uninitialized, .invalid_input, 'invalid json node kind')
		}
	}
}

// encode_from_view_into serializes view into dst according to key_order, limits, and esc.
// Error-atomic: preflights exact encoded length and all limits before writing any byte to dst.
pub fn encode_from_view_into(mut dst []u8, view JsonView, key_order KeyOrderPolicy, limits JsonLimits, esc EscapePolicy) !int {
	if !view.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json view')
	}
	if key_order == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'key order policy cannot be unset')
	}
	limits.validate()!
	if esc == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'escape policy cannot be unset')
	}
	mut measure_enc := Encoder{
		limits:       limits
		esc:          esc
		state:        .root_empty
		initialized:  true
		measure_only: true
	}
	encode_node_recursive(mut measure_enc, view.input, view.nodes, view.idx, key_order)!
	measure_enc.finish()!
	if measure_enc.written_len() > dst.len {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small')
	}
	mut enc := new_encoder_into(mut dst, limits, esc)!
	encode_node_recursive(mut enc, view.input, view.nodes, view.idx, key_order)!
	enc.finish()!
	return enc.written_len()
}

// encode_canonical_from_view_into serializes view with keys sorted lexicographically by decoded UTF-8 bytes.
pub fn encode_canonical_from_view_into(mut dst []u8, view JsonView, limits JsonLimits, esc EscapePolicy) !int {
	return encode_from_view_into(mut dst, view, .sorted_canonical, limits, esc)
}
