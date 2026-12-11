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

@[inline]
fn is_json_ws(b u8) bool {
	return b == 0x20 || b == 0x09 || b == 0x0a || b == 0x0d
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

fn parse_hex4(input []u8, pos int) !u32 {
	if input.len - pos < 4 {
		return errors.new_literal(err_invalid_escape, .corrupt, 'truncated unicode escape')
	}
	mut val := u32(0)
	for i := 0; i < 4; i++ {
		d := hex_val(input[pos + i])
		if d < 0 {
			return errors.new_literal(err_invalid_escape, .corrupt, 'invalid hex digit in unicode escape')
		}
		val = (val << 4) | u32(d)
	}
	return val
}

fn skip_ws(input []u8, start int) int {
	mut p := start
	for p < input.len && is_json_ws(input[p]) {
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

fn scan_string_token(input []u8, start int, max_string_bytes u64) !int {
	if start >= input.len || input[start] != `"` {
		return errors.new_literal(err_syntax, .corrupt, 'expected opening quote')
	}
	mut p := start + 1
	mut decoded_len := u64(0)
	for p < input.len {
		b := input[p]
		if b == `"` {
			p++
			if decoded_len > max_string_bytes {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string exceeds max_string_bytes')
			}
			return p
		}
		if b < 0x20 {
			return errors.new_literal(err_syntax, .corrupt, 'unescaped control character in string')
		}
		if b == `\\` {
			p++
			if p >= input.len {
				return errors.new_literal(err_invalid_escape, .corrupt, 'unterminated escape sequence')
			}
			esc := input[p]
			if esc == `"` || esc == `\\` || esc == `/` || esc == `b` || esc == `f`
				|| esc == `n` || esc == `r` || esc == `t` {
				p++
				decoded_len++
			} else if esc == `u` {
				code := parse_hex4(input, p + 1)!
				p += 5
				if code >= 0xd800 && code <= 0xdbff {
					if input.len - p < 6 || input[p] != `\\` || input[p + 1] != `u` {
						return errors.new_literal(err_invalid_surrogate, .corrupt, 'lone high utf-16 surrogate')
					}
					low := parse_hex4(input, p + 2)!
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
			continue
		}
		p++
		decoded_len++
		if decoded_len > max_string_bytes {
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string exceeds max_string_bytes')
		}
	}
	return errors.new_literal(err_syntax, .corrupt, 'unterminated string')
}

fn scan_number_token(input []u8, start int) !int {
	mut p := start
	if p >= input.len {
		return errors.new_literal(err_invalid_number, .corrupt, 'empty number')
	}
	if input[p] == `-` {
		p++
		if p >= input.len {
			return errors.new_literal(err_invalid_number, .corrupt, 'trailing minus in number')
		}
	}
	if input[p] == `0` {
		p++
		if p < input.len && is_ascii_digit(input[p]) {
			return errors.new_literal(err_invalid_number, .corrupt, 'leading zero in number')
		}
	} else if input[p] >= `1` && input[p] <= `9` {
		p++
		for p < input.len && is_ascii_digit(input[p]) {
			p++
		}
	} else {
		return errors.new_literal(err_invalid_number, .corrupt, 'invalid number integer part')
	}
	if p < input.len && input[p] == `.` {
		p++
		if p >= input.len || !is_ascii_digit(input[p]) {
			return errors.new_literal(err_invalid_number, .corrupt, 'invalid number fraction part')
		}
		for p < input.len && is_ascii_digit(input[p]) {
			p++
		}
	}
	if p < input.len && (input[p] == `e` || input[p] == `E`) {
		p++
		if p < input.len && (input[p] == `+` || input[p] == `-`) {
			p++
		}
		if p >= input.len || !is_ascii_digit(input[p]) {
			return errors.new_literal(err_invalid_number, .corrupt, 'invalid number exponent')
		}
		for p < input.len && is_ascii_digit(input[p]) {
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid utf-8 in json input')
	}
	return Tokenizer{
		input:       input
		limits:      limits
		state:       .root_value
		initialized: true
	}
}

fn (t &Tokenizer) after_scalar_state(cur_depth int) TokState {
	if cur_depth == 0 {
		return .root_eof
	}
	if t.stack_is_object(cur_depth - 1) {
		return .obj_comma_or_end
	}
	return .arr_comma_or_end
}

fn (t &Tokenizer) scan_value_at(p int) !(Token, int, TokState, int, bool) {
	if p >= t.input.len {
		return errors.new_literal(err_syntax, .corrupt, 'unexpected end of json input')
	}
	b := t.input[p]
	if b == `{` {
		if t.depth + 1 > t.limits.max_depth || t.depth + 1 > max_supported_depth {
			return errors.new_literal(err_depth_exceeded, .limit_exceeded, 'json nesting depth exceeded')
		}
		tok := Token{
			kind:  .object_start
			start: p
			end:   p + 1
			depth: t.depth
		}
		return tok, p + 1, .obj_first_or_end, t.depth + 1, true
	}
	if b == `[` {
		if t.depth + 1 > t.limits.max_depth || t.depth + 1 > max_supported_depth {
			return errors.new_literal(err_depth_exceeded, .limit_exceeded, 'json nesting depth exceeded')
		}
		tok := Token{
			kind:  .array_start
			start: p
			end:   p + 1
			depth: t.depth
		}
		return tok, p + 1, .arr_first_or_end, t.depth + 1, false
	}
	if b == `"` {
		end_pos := scan_string_token(t.input, p, t.limits.max_string_bytes)!
		tok := Token{
			kind:  .string_lit
			start: p
			end:   end_pos
			depth: t.depth
		}
		return tok, end_pos, t.after_scalar_state(t.depth), t.depth, false
	}
	if b == `-` || b == `+` || b == `.` || is_ascii_digit(b) {
		end_pos := scan_number_token(t.input, p)!
		tok := Token{
			kind:  .number_lit
			start: p
			end:   end_pos
			depth: t.depth
		}
		return tok, end_pos, t.after_scalar_state(t.depth), t.depth, false
	}
	if b == `t` {
		if t.input.len - p >= 4 && t.input[p + 1] == `r` && t.input[p + 2] == `u`
			&& t.input[p + 3] == `e` {
			tok := Token{
				kind:  .bool_true
				start: p
				end:   p + 4
				depth: t.depth
			}
			return tok, p + 4, t.after_scalar_state(t.depth), t.depth, false
		}
		return errors.new_literal(err_syntax, .corrupt, 'invalid literal')
	}
	if b == `f` {
		if t.input.len - p >= 5 && t.input[p + 1] == `a` && t.input[p + 2] == `l`
			&& t.input[p + 3] == `s` && t.input[p + 4] == `e` {
			tok := Token{
				kind:  .bool_false
				start: p
				end:   p + 5
				depth: t.depth
			}
			return tok, p + 5, t.after_scalar_state(t.depth), t.depth, false
		}
		return errors.new_literal(err_syntax, .corrupt, 'invalid literal')
	}
	if b == `n` {
		if t.input.len - p >= 4 && t.input[p + 1] == `u` && t.input[p + 2] == `l`
			&& t.input[p + 3] == `l` {
			tok := Token{
				kind:  .null_lit
				start: p
				end:   p + 4
				depth: t.depth
			}
			return tok, p + 4, t.after_scalar_state(t.depth), t.depth, false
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
	mut p := skip_ws(t.input, t.pos)
	match t.state {
		.root_eof {
			if p < t.input.len {
				return errors.new_literal(err_syntax, .corrupt, 'trailing data after root json value')
			}
			t.pos = p
			t.done = true
			return Token{}, false
		}
		.root_value {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			tok, next_p, next_state, next_depth, is_obj := t.scan_value_at(p)!
			if next_depth > t.depth {
				t.set_stack_kind(t.depth, is_obj)
			}
			t.pos = next_p
			t.state = next_state
			t.depth = next_depth
			t.token_count++
			return tok, true
		}
		.obj_first_or_end {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			if p >= t.input.len {
				return errors.new_literal(err_syntax, .corrupt, 'unterminated object')
			}
			if t.input[p] == `}` {
				new_depth := t.depth - 1
				tok := Token{
					kind:  .object_end
					start: p
					end:   p + 1
					depth: new_depth
				}
				t.pos = p + 1
				t.depth = new_depth
				t.state = t.after_scalar_state(new_depth)
				t.token_count++
				return tok, true
			}
			if t.input[p] != `"` {
				return errors.new_literal(err_syntax, .corrupt, 'expected object key string')
			}
			end_pos := scan_string_token(t.input, p, t.limits.max_string_bytes)!
			tok := Token{
				kind:  .key_name
				start: p
				end:   end_pos
				depth: t.depth
			}
			t.pos = end_pos
			t.state = .obj_colon
			t.token_count++
			return tok, true
		}
		.obj_colon {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			if p >= t.input.len || t.input[p] != `:` {
				return errors.new_literal(err_syntax, .corrupt, 'expected colon after object key')
			}
			p = skip_ws(t.input, p + 1)
			tok, next_p, next_state, next_depth, is_obj := t.scan_value_at(p)!
			if next_depth > t.depth {
				t.set_stack_kind(t.depth, is_obj)
			}
			t.pos = next_p
			t.state = next_state
			t.depth = next_depth
			t.token_count++
			return tok, true
		}
		.obj_comma_or_end {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			if p >= t.input.len {
				return errors.new_literal(err_syntax, .corrupt, 'unterminated object')
			}
			if t.input[p] == `}` {
				new_depth := t.depth - 1
				tok := Token{
					kind:  .object_end
					start: p
					end:   p + 1
					depth: new_depth
				}
				t.pos = p + 1
				t.depth = new_depth
				t.state = t.after_scalar_state(new_depth)
				t.token_count++
				return tok, true
			}
			if t.input[p] != `,` {
				return errors.new_literal(err_syntax, .corrupt, 'expected comma or closing brace in object')
			}
			p = skip_ws(t.input, p + 1)
			if p >= t.input.len || t.input[p] != `"` {
				return errors.new_literal(err_syntax, .corrupt, 'expected object key after comma')
			}
			end_pos := scan_string_token(t.input, p, t.limits.max_string_bytes)!
			tok := Token{
				kind:  .key_name
				start: p
				end:   end_pos
				depth: t.depth
			}
			t.pos = end_pos
			t.state = .obj_colon
			t.token_count++
			return tok, true
		}
		.arr_first_or_end {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			if p >= t.input.len {
				return errors.new_literal(err_syntax, .corrupt, 'unterminated array')
			}
			if t.input[p] == `]` {
				new_depth := t.depth - 1
				tok := Token{
					kind:  .array_end
					start: p
					end:   p + 1
					depth: new_depth
				}
				t.pos = p + 1
				t.depth = new_depth
				t.state = t.after_scalar_state(new_depth)
				t.token_count++
				return tok, true
			}
			tok, next_p, next_state, next_depth, is_obj := t.scan_value_at(p)!
			if next_depth > t.depth {
				t.set_stack_kind(t.depth, is_obj)
			}
			t.pos = next_p
			t.state = next_state
			t.depth = next_depth
			t.token_count++
			return tok, true
		}
		.arr_comma_or_end {
			if t.token_count >= t.limits.max_tokens {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
			}
			if p >= t.input.len {
				return errors.new_literal(err_syntax, .corrupt, 'unterminated array')
			}
			if t.input[p] == `]` {
				new_depth := t.depth - 1
				tok := Token{
					kind:  .array_end
					start: p
					end:   p + 1
					depth: new_depth
				}
				t.pos = p + 1
				t.depth = new_depth
				t.state = t.after_scalar_state(new_depth)
				t.token_count++
				return tok, true
			}
			if t.input[p] != `,` {
				return errors.new_literal(err_syntax, .corrupt, 'expected comma or closing bracket in array')
			}
			p = skip_ws(t.input, p + 1)
			tok, next_p, next_state, next_depth, is_obj := t.scan_value_at(p)!
			if next_depth > t.depth {
				t.set_stack_kind(t.depth, is_obj)
			}
			t.pos = next_p
			t.state = next_state
			t.depth = next_depth
			t.token_count++
			return tok, true
		}
	}
}
