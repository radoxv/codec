// Module json provides strict RFC 8259 incremental JSON tokenization,
// zero-copy structural-index JsonView, schema-checked typed decoding,
// and bounded/canonical JSON encoding.
module json

import base.errors

// Stable error codes for module codec.json (30200..30299).
pub const err_invalid_policy = 30201
pub const err_invalid_limits = 30202
pub const err_uninitialized = 30203
pub const err_invalid_utf8 = 30204
pub const err_bom_rejected = 30205
pub const err_syntax = 30206
pub const err_invalid_escape = 30207
pub const err_invalid_surrogate = 30208
pub const err_invalid_number = 30209
pub const err_depth_exceeded = 30210
pub const err_limit_exceeded = 30211
pub const err_duplicate_key = 30212
pub const err_type_mismatch = 30213
pub const err_non_finite_float = 30214
pub const err_buffer_too_small = 30215

// max_supported_depth is the maximum nesting depth supported by codec.json.
pub const max_supported_depth = 256

// DuplicateKeyPolicy controls how duplicate object keys are handled during parsing.
pub enum DuplicateKeyPolicy {
	unset
	reject
	last_wins
}

// EscapePolicy controls string escaping during JSON encoding.
pub enum EscapePolicy {
	unset
	minimal
	escape_non_ascii
}

// KeyOrderPolicy controls object key ordering when serializing from a JsonView.
pub enum KeyOrderPolicy {
	unset
	preserve
	sorted_canonical
}

// UnknownFieldPolicy controls how unexpected JSON object keys are handled in typed/schema decoding.
pub enum UnknownFieldPolicy {
	unset
	reject
	ignore
}

// JsonLimits configures explicit positive resource bounds for JSON parsing and encoding.
pub struct JsonLimits {
pub:
	max_bytes        u64
	max_depth        int
	max_tokens       int
	max_string_bytes u64
	max_members      int
}

// validate rejects any non-positive limit field or max_depth > max_supported_depth with err_invalid_limits.
pub fn (l JsonLimits) validate() ! {
	if l.max_bytes == 0 || l.max_depth <= 0 || l.max_depth > max_supported_depth
		|| l.max_tokens <= 0 || l.max_string_bytes == 0 || l.max_members <= 0 {
		return errors.new_literal(err_invalid_limits, .invalid_input, 'json limits must be > 0 and max_depth <= max_supported_depth')
	}
}

// TokenKind identifies the lexical token emitted by Tokenizer.next().
pub enum TokenKind {
	unset
	object_start
	object_end
	array_start
	array_end
	key_name
	string_lit
	number_lit
	bool_true
	bool_false
	null_lit
}

// ValueKind identifies the JSON value type of a JsonView.
pub enum ValueKind {
	unset
	null_val
	bool_val
	number_val
	string_val
	array_val
	object_val
}

// Token is a 0-heap lexical token referencing byte offsets [start, end) in the input buffer.
pub struct Token {
pub:
	kind  TokenKind
	start int
	end   int
	depth int
}
