module json

import base.errors
import kernels.bytes

enum TokState {
	root_value
	root_eof
	obj_first_or_end
	obj_colon
	obj_comma_or_end
	arr_first_or_end
	arr_comma_or_end
}

// Tokenizer is a 0-heap incremental RFC 8259 pull lexer.
// Borrows input []u8; input must remain alive and immutable during tokenization.
pub struct Tokenizer {
	input  []u8
	ptr    &u8 = unsafe { nil }
	len    int
	limits JsonLimits
mut:
	pos         int
	depth       int
	token_count int
	state       TokState
	s0          u64
	s1          u64
	s2          u64
	s3          u64
	initialized bool
	done        bool
}

// 256-byte JSON lexical class table:
// bit 0: RFC 8259 whitespace (0x20, 0x09, 0x0a, 0x0d)
// bit 1: string scan stop byte (<0x20, '"', '\\')
// bit 2: ASCII digit ('0'..'9')
const json_char_cls = [
	u8(2),
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	3,
	3,
	2,
	2,
	3,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	1,
	0,
	2,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	4,
	4,
	4,
	4,
	4,
	4,
	4,
	4,
	4,
	4,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	2,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
]!

@[inline]
fn json_cls_of(b u8) u8 {
	return unsafe { (&u8(&json_char_cls[0]))[b] }
}

@[inline]
fn json_load_u64_le(p &u8, off int) u64 {
	$if little_endian {
		mut v := u64(0)
		unsafe {
			C.memcpy(&v, p + off, 8)
		}
		return v
	} $else {
		unsafe {
			return u64(p[off]) | (u64(p[off + 1]) << 8) | (u64(p[off + 2]) << 16) | (u64(p[off + 3]) << 24) | (u64(p[off + 4]) << 32) | (u64(p[off + 5]) << 40) | (u64(p[off + 6]) << 48) | (u64(p[off + 7]) << 56)
		}
	}
}

@[inline]
fn json_ctz64(x u64) int {
	mut v := x
	mut n := 0
	if (v & u64(0xffffffff)) == 0 {
		n += 32
		v >>= 32
	}
	if (v & u64(0xffff)) == 0 {
		n += 16
		v >>= 16
	}
	if (v & u64(0xff)) == 0 {
		n += 8
		v >>= 8
	}
	if (v & u64(0xf)) == 0 {
		n += 4
		v >>= 4
	}
	if (v & u64(0x3)) == 0 {
		n += 2
		v >>= 2
	}
	if (v & u64(0x1)) == 0 {
		n += 1
	}
	return n
}

@[inline]
fn json_eq_mask_lane(w u64, bcast u64) u64 {
	v := w ^ bcast
	return ~((v & u64(0x7f7f7f7f7f7f7f7f)) + u64(0x7f7f7f7f7f7f7f7f)) & ~v & u64(0x8080808080808080)
}

@[inline]
fn json_lt20_mask_lane(w u64) u64 {
	return (((w & u64(0x7f7f7f7f7f7f7f7f)) + u64(0x6060606060606060)) ^ u64(0x8080808080808080)) & ~w & u64(0x8080808080808080)
}

@[inline]
fn is_ascii_digit(b u8) bool {
	return b >= `0` && b <= `9`
}

@[inline]
fn hex_val(b u8) int {
	if b >= `0` && b <= `9` {
		return int(b - `0`)
	}
	if b >= `a` && b <= `f` {
		return int(b - `a`) + 10
	}
	if b >= `A` && b <= `F` {
		return int(b - `A`) + 10
	}
	return -1
}

fn parse_hex4_ptr(ptr &u8, len int, pos int) !u32 {
	if len - pos < 4 {
		return errors.new_literal(err_invalid_escape, .corrupt, 'truncated unicode escape')
	}
	d0 := hex_val(unsafe { ptr[pos] })
	d1 := hex_val(unsafe { ptr[pos + 1] })
	d2 := hex_val(unsafe { ptr[pos + 2] })
	d3 := hex_val(unsafe { ptr[pos + 3] })
	if (d0 | d1 | d2 | d3) < 0 {
		return errors.new_literal(err_invalid_escape, .corrupt, 'invalid hex digit in unicode escape')
	}
	return (u32(d0) << 12) | (u32(d1) << 8) | (u32(d2) << 4) | u32(d3)
}

@[inline]
fn skip_ws_ptr(ptr &u8, len int, start int) int {
	mut p := start
	if p >= len || (json_cls_of(unsafe { ptr[p] }) & 1) == 0 {
		return p
	}
	p++
	if p >= len || (json_cls_of(unsafe { ptr[p] }) & 1) == 0 {
		return p
	}
	p++
	for p < len && (json_cls_of(unsafe { ptr[p] }) & 1) != 0 {
		if len - p >= 8 && json_load_u64_le(ptr, p) == u64(0x2020202020202020) {
			p += 8
			continue
		}
		p++
	}
	return p
}

fn (t &Tokenizer) stack_is_object(d int) bool {
	word := d >> 6
	bit := u64(1) << u64(d & 63)
	val := match word {
		0 { t.s0 }
		1 { t.s1 }
		2 { t.s2 }
		else { t.s3 }
	}
	return (val & bit) != 0
}

fn (mut t Tokenizer) set_stack_kind(d int, is_obj bool) {
	word := d >> 6
	bit := u64(1) << u64(d & 63)
	match word {
		0 {
			if is_obj {
				t.s0 |= bit
			} else {
				t.s0 &= ~bit
			}
		}
		1 {
			if is_obj {
				t.s1 |= bit
			} else {
				t.s1 &= ~bit
			}
		}
		2 {
			if is_obj {
				t.s2 |= bit
			} else {
				t.s2 &= ~bit
			}
		}
		else {
			if is_obj {
				t.s3 |= bit
			} else {
				t.s3 &= ~bit
			}
		}
	}
}

fn scan_string_token_ptr(ptr &u8, len int, start int, max_string_bytes u64) !int {
	if start >= len || unsafe { ptr[start] } != `"` {
		return errors.new_literal(err_syntax, .corrupt, 'expected opening quote')
	}
	mut p := start + 1
	mut decoded_len := u64(0)
	for p < len {
		run_start := p
		// Fast scalar probe for short keys/strings (<=8 bytes) before engaging 8-byte SWAR.
		probe_len := if len - p < 8 { len - p } else { 8 }
		probe_end := p + probe_len
		for p < probe_end && (json_cls_of(unsafe { ptr[p] }) & 2) == 0 {
			p++
		}
		if p == probe_end {
			for len - p >= 8 {
				w := json_load_u64_le(ptr, p)
				special := json_lt20_mask_lane(w) | json_eq_mask_lane(w, u64(0x2222222222222222)) | json_eq_mask_lane(w,
					u64(0x5c5c5c5c5c5c5c5c))
				if special == 0 {
					p += 8
					continue
				}
				p += json_ctz64(special) >> 3
				break
			}
			for p < len && (json_cls_of(unsafe { ptr[p] }) & 2) == 0 {
				p++
			}
		}
		decoded_len += u64(p - run_start)
		if decoded_len > max_string_bytes {
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string exceeds max_string_bytes')
		}
		if p >= len {
			break
		}
		b := unsafe { ptr[p] }
		if b == `"` {
			return p + 1
		}
		if b < 0x20 {
			return errors.new_literal(err_syntax, .corrupt, 'unescaped control character in string')
		}
		p++
		if p >= len {
			return errors.new_literal(err_invalid_escape, .corrupt, 'unterminated escape sequence')
		}
		esc := unsafe { ptr[p] }
		if esc == `"` || esc == `\\` || esc == `/` || esc == `b` || esc == `f` || esc == `n`
			|| esc == `r` || esc == `t` {
			p++
			decoded_len++
		} else if esc == `u` {
			code := parse_hex4_ptr(ptr, len, p + 1)!
			p += 5
			if code >= 0xd800 && code <= 0xdbff {
				if len - p < 6 || unsafe { ptr[p] } != `\\` || unsafe { ptr[p + 1] } != `u` {
					return errors.new_literal(err_invalid_surrogate, .corrupt, 'lone high utf-16 surrogate')
				}
				low := parse_hex4_ptr(ptr, len, p + 2)!
				if low < 0xdc00 || low > 0xdfff {
					return errors.new_literal(err_invalid_surrogate, .corrupt, 'invalid low utf-16 surrogate')
				}
				p += 6
				decoded_len += 4
			} else if code >= 0xdc00 && code <= 0xdfff {
				return errors.new_literal(err_invalid_surrogate, .corrupt, 'lone low utf-16 surrogate')
			} else if code <= 0x7f {
				decoded_len++
			} else if code <= 0x7ff {
				decoded_len += 2
			} else {
				decoded_len += 3
			}
		} else {
			return errors.new_literal(err_invalid_escape, .corrupt, 'invalid escape character')
		}
		if decoded_len > max_string_bytes {
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string exceeds max_string_bytes')
		}
	}
	return errors.new_literal(err_syntax, .corrupt, 'unterminated string')
}

fn scan_number_token_ptr(ptr &u8, len int, start int) !int {
	mut p := start
	if p >= len {
		return errors.new_literal(err_invalid_number, .corrupt, 'empty number')
	}
	if unsafe { ptr[p] } == `-` {
		p++
		if p >= len {
			return errors.new_literal(err_invalid_number, .corrupt, 'trailing minus in number')
		}
	}
	b0 := unsafe { ptr[p] }
	if b0 == `0` {
		p++
		if p < len && (json_cls_of(unsafe { ptr[p] }) & 4) != 0 {
			return errors.new_literal(err_invalid_number, .corrupt, 'leading zero in number')
		}
	} else if b0 >= `1` && b0 <= `9` {
		p++
		for p < len && (json_cls_of(unsafe { ptr[p] }) & 4) != 0 {
			p++
		}
	} else {
		return errors.new_literal(err_invalid_number, .corrupt, 'invalid number integer part')
	}
	if p < len && unsafe { ptr[p] } == `.` {
		p++
		if p >= len || (json_cls_of(unsafe { ptr[p] }) & 4) == 0 {
			return errors.new_literal(err_invalid_number, .corrupt, 'invalid number fraction part')
		}
		p++
		for p < len && (json_cls_of(unsafe { ptr[p] }) & 4) != 0 {
			p++
		}
	}
	if p < len && (unsafe { ptr[p] } == `e` || unsafe { ptr[p] } == `E`) {
		p++
		if p < len && (unsafe { ptr[p] } == `+` || unsafe { ptr[p] } == `-`) {
			p++
		}
		if p >= len || (json_cls_of(unsafe { ptr[p] }) & 4) == 0 {
			return errors.new_literal(err_invalid_number, .corrupt, 'invalid number exponent')
		}
		p++
		for p < len && (json_cls_of(unsafe { ptr[p] }) & 4) != 0 {
			p++
		}
	}
	return p
}

// new_tokenizer validates limits, input length, absence of UTF-8 BOM, and strict RFC 3629 UTF-8.
pub fn new_tokenizer(input []u8, limits JsonLimits) !Tokenizer {
	limits.validate()!
	if u64(input.len) > limits.max_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'input exceeds max_bytes')
	}
	if input.len >= 3 && input[0] == 0xef && input[1] == 0xbb && input[2] == 0xbf {
		return errors.new_literal(err_bom_rejected, .invalid_input, 'utf-8 bom is not allowed')
	}
	bytes.validate_utf8(input) or {
		errors.destroy_error(err)
		return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid utf-8 in json input')
	}
	return Tokenizer{
		input:       input
		ptr:         unsafe { &u8(input.data) }
		len:         input.len
		limits:      limits
		state:       .root_value
		initialized: true
	}
}

@[inline]
fn (t &Tokenizer) after_scalar_state(cur_depth int) TokState {
	if cur_depth == 0 {
		return .root_eof
	}
	if t.stack_is_object(cur_depth - 1) {
		return .obj_comma_or_end
	}
	return .arr_comma_or_end
}

// commit_value_at validates and commits a single JSON value token at offset p.
// Error-atomic: t is strictly unchanged on any returned error.
@[inline]
fn (mut t Tokenizer) commit_value_at(p int) !Token {
	if p >= t.len {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected end of json input')
	}
	b := unsafe { t.ptr[p] }
	if b == `"` {
		end_pos := scan_string_token_ptr(t.ptr, t.len, p, t.limits.max_string_bytes)!
		t.pos = end_pos
		t.state = t.after_scalar_state(t.depth)
		t.token_count++
		return Token{
			kind:  .string_lit
			start: p
			end:   end_pos
			depth: t.depth
		}
	}
	if (json_cls_of(b) & 4) != 0 || b == `-` || b == `+` || b == `.` {
		end_pos := scan_number_token_ptr(t.ptr, t.len, p)!
		t.pos = end_pos
		t.state = t.after_scalar_state(t.depth)
		t.token_count++
		return Token{
			kind:  .number_lit
			start: p
			end:   end_pos
			depth: t.depth
		}
	}
	if b == `{` {
		if t.depth + 1 > t.limits.max_depth || t.depth + 1 > max_supported_depth {
			return errors.new_literal(err_depth_exceeded, .limit_exceeded, 'json nesting depth exceeded')
		}
		d := t.depth
		t.set_stack_kind(d, true)
		t.pos = p + 1
		t.depth = d + 1
		t.state = .obj_first_or_end
		t.token_count++
		return Token{
			kind:  .object_start
			start: p
			end:   p + 1
			depth: d
		}
	}
	if b == `[` {
		if t.depth + 1 > t.limits.max_depth || t.depth + 1 > max_supported_depth {
			return errors.new_literal(err_depth_exceeded, .limit_exceeded, 'json nesting depth exceeded')
		}
		d := t.depth
		t.set_stack_kind(d, false)
		t.pos = p + 1
		t.depth = d + 1
		t.state = .arr_first_or_end
		t.token_count++
		return Token{
			kind:  .array_start
			start: p
			end:   p + 1
			depth: d
		}
	}
	if b == `t` {
		if t.len - p >= 4 && unsafe { t.ptr[p + 1] } == `r` && unsafe { t.ptr[p + 2] } == `u`
			&& unsafe { t.ptr[p + 3] } == `e` {
			t.pos = p + 4
			t.state = t.after_scalar_state(t.depth)
			t.token_count++
			return Token{
				kind:  .bool_true
				start: p
				end:   p + 4
				depth: t.depth
			}
		}
		return errors.new_literal(err_syntax, .corrupt, 'invalid literal')
	}
	if b == `f` {
		if t.len - p >= 5 && unsafe { t.ptr[p + 1] } == `a` && unsafe { t.ptr[p + 2] } == `l`
			&& unsafe { t.ptr[p + 3] } == `s` && unsafe { t.ptr[p + 4] } == `e` {
			t.pos = p + 5
			t.state = t.after_scalar_state(t.depth)
			t.token_count++
			return Token{
				kind:  .bool_false
				start: p
				end:   p + 5
				depth: t.depth
			}
		}
		return errors.new_literal(err_syntax, .corrupt, 'invalid literal')
	}
	if b == `n` {
		if t.len - p >= 4 && unsafe { t.ptr[p + 1] } == `u` && unsafe { t.ptr[p + 2] } == `l`
			&& unsafe { t.ptr[p + 3] } == `l` {
			t.pos = p + 4
			t.state = t.after_scalar_state(t.depth)
			t.token_count++
			return Token{
				kind:  .null_lit
				start: p
				end:   p + 4
				depth: t.depth
			}
		}
		return errors.new_literal(err_syntax, .corrupt, 'invalid literal')
	}
	return errors.new_literal(err_syntax, .corrupt, 'unexpected character in json value')
}

// next advances the pull tokenizer by one token, returning (Token{}, false) at clean EOF.
// Cursor state is strictly unchanged if an error is returned.
pub fn (mut t Tokenizer) next() !(Token, bool) {
	if !t.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized tokenizer')
	}
	if t.done {
		return Token{}, false
	}
	mut p := skip_ws_ptr(t.ptr, t.len, t.pos)
	match t.state {
		.obj_colon {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			if p >= t.len || unsafe { t.ptr[p] } != `:` {
				return errors.new_literal(err_syntax, .corrupt, 'expected colon after object key')
			}
			p = skip_ws_ptr(t.ptr, t.len, p + 1)
			tok := t.commit_value_at(p)!
			return tok, true
		}
		.obj_comma_or_end {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			if p >= t.len {
				return errors.new_literal(err_syntax, .corrupt, 'unterminated object')
			}
			b := unsafe { t.ptr[p] }
			if b == `,` {
				p = skip_ws_ptr(t.ptr, t.len, p + 1)
				if p >= t.len || unsafe { t.ptr[p] } != `"` {
					return errors.new_literal(err_syntax, .corrupt, 'expected object key after comma')
				}
				end_pos := scan_string_token_ptr(t.ptr, t.len, p, t.limits.max_string_bytes)!
				t.pos = end_pos
				t.state = .obj_colon
				t.token_count++
				return Token{
					kind:  .key_name
					start: p
					end:   end_pos
					depth: t.depth
				}, true
			}
			if b == `}` {
				new_depth := t.depth - 1
				t.pos = p + 1
				t.depth = new_depth
				t.state = t.after_scalar_state(new_depth)
				t.token_count++
				return Token{
					kind:  .object_end
					start: p
					end:   p + 1
					depth: new_depth
				}, true
			}
			return errors.new_literal(err_syntax, .corrupt, 'expected comma or closing brace in object')
		}
		.arr_comma_or_end {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			if p >= t.len {
				return errors.new_literal(err_syntax, .corrupt, 'unterminated array')
			}
			b := unsafe { t.ptr[p] }
			if b == `,` {
				p = skip_ws_ptr(t.ptr, t.len, p + 1)
				tok := t.commit_value_at(p)!
				return tok, true
			}
			if b == `]` {
				new_depth := t.depth - 1
				t.pos = p + 1
				t.depth = new_depth
				t.state = t.after_scalar_state(new_depth)
				t.token_count++
				return Token{
					kind:  .array_end
					start: p
					end:   p + 1
					depth: new_depth
				}, true
			}
			return errors.new_literal(err_syntax, .corrupt, 'expected comma or closing bracket in array')
		}
		.obj_first_or_end {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			if p >= t.len {
				return errors.new_literal(err_syntax, .corrupt, 'unterminated object')
			}
			if unsafe { t.ptr[p] } == `}` {
				new_depth := t.depth - 1
				t.pos = p + 1
				t.depth = new_depth
				t.state = t.after_scalar_state(new_depth)
				t.token_count++
				return Token{
					kind:  .object_end
					start: p
					end:   p + 1
					depth: new_depth
				}, true
			}
			if unsafe { t.ptr[p] } != `"` {
				return errors.new_literal(err_syntax, .corrupt, 'expected object key string')
			}
			end_pos := scan_string_token_ptr(t.ptr, t.len, p, t.limits.max_string_bytes)!
			t.pos = end_pos
			t.state = .obj_colon
			t.token_count++
			return Token{
				kind:  .key_name
				start: p
				end:   end_pos
				depth: t.depth
			}, true
		}
		.arr_first_or_end {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			if p >= t.len {
				return errors.new_literal(err_syntax, .corrupt, 'unterminated array')
			}
			if unsafe { t.ptr[p] } == `]` {
				new_depth := t.depth - 1
				t.pos = p + 1
				t.depth = new_depth
				t.state = t.after_scalar_state(new_depth)
				t.token_count++
				return Token{
					kind:  .array_end
					start: p
					end:   p + 1
					depth: new_depth
				}, true
			}
			tok := t.commit_value_at(p)!
			return tok, true
		}
		.root_value {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			tok := t.commit_value_at(p)!
			return tok, true
		}
		.root_eof {
			if p < t.len {
				return errors.new_literal(err_syntax, .corrupt, 'trailing data after root json value')
			}
			t.pos = p
			t.done = true
			return Token{}, false
		}
	}
}
