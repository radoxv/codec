# Module `codec.json`

Strict RFC 8259 JSON incremental tokenizer, zero-copy structural-index
`JsonView`, schema-checked typed decoding, and bounded/canonical JSON encoding
(`import codec.json` or `import codec.json as cjson`).

- **V6 Atlas Surface:** `codec.json` (P2)
- **Internal Imports:** `codec`, `codec.schema` (Layer 1 → Layer 0)
- **External / `vlib` Imports:** `base.errors`, `memory`, `kernels.bytes`, `math`, `strconv`
- **Error Code Range:** `30200..30299`

## Error Codes

```v
pub const err_invalid_policy = 30201      // .invalid_input
pub const err_invalid_limits = 30202      // .invalid_input
pub const err_uninitialized = 30203       // .invalid_input
pub const err_invalid_utf8 = 30204        // .invalid_input
pub const err_bom_rejected = 30205        // .invalid_input
pub const err_syntax = 30206              // .corrupt
pub const err_invalid_escape = 30207      // .corrupt
pub const err_invalid_surrogate = 30208   // .corrupt
pub const err_invalid_number = 30209      // .corrupt
pub const err_depth_exceeded = 30210      // .limit_exceeded
pub const err_limit_exceeded = 30211      // .limit_exceeded
pub const err_duplicate_key = 30212       // .conflict
pub const err_type_mismatch = 30213       // .invalid_input
pub const err_non_finite_float = 30214    // .invalid_input
pub const err_buffer_too_small = 30215    // .limit_exceeded
```

## Explicit Policies & Limits

- `pub enum DuplicateKeyPolicy { unset reject last_wins }`
- `pub enum EscapePolicy { unset minimal escape_non_ascii }`
- `pub enum KeyOrderPolicy { unset preserve sorted_canonical }`
- `pub enum UnknownFieldPolicy { unset reject ignore }`
- `pub const max_supported_depth = 256`
- `pub struct JsonLimits`:
  - `pub: max_bytes u64`
  - `pub: max_depth int`
  - `pub: max_tokens int`
  - `pub: max_string_bytes u64`
  - `pub: max_members int`
  - `validate() !` requires every field `> 0` and `max_depth <= max_supported_depth` (`256`); zero value `JsonLimits{}` fails closed with `err_invalid_limits`.

## Core Types & Functions

### 1. Incremental Pull Tokenizer
- `pub enum TokenKind { unset object_start object_end array_start array_end key_name string_lit number_lit bool_true bool_false null_lit }`
- `pub enum ValueKind { unset null_val bool_val number_val string_val array_val object_val }`
- `pub struct Token { pub: kind TokenKind; start int; end int; depth int }` (0 heap; byte offsets into the original input buffer; zero value has `kind == .unset`).
- `new_tokenizer(input []u8, limits JsonLimits) !Tokenizer` — validates `limits`, checks `input.len <= limits.max_bytes`, rejects UTF-8 BOM (`0xEF 0xBB 0xBF`), and validates strict RFC 3629 UTF-8 via `kernels.bytes.validate_utf8`. Uses a 256-byte lexical class table and adaptive 8-byte SWAR scanning for strings and whitespace with zero heap allocations.
- `(mut t Tokenizer) next() !(Token, bool)` — Design Standard 0.2 fallible cursor: returns `(Token{}, false)` cleanly at EOF after a complete root value (for example, `{"a":1,"b":[true,null]}` yields **9** tokens then `(Token{}, false)`). Fails atomically (cursor offset/depth unchanged) on syntax errors, trailing garbage, lone or reversed surrogates, unescaped controls, invalid numbers, or depth/token/string cap breaches. `max_string_bytes` caps the decoded UTF-8 length of every string/key; `max_depth` accepts nesting depth `<= max_depth` and rejects `max_depth + 1`.

### 2. Structural-Index `JsonDocument` & Borrowed `JsonView`
- `parse(input []u8, limits JsonLimits, dup_policy DuplicateKeyPolicy) !JsonDocument` — validates UTF-8 once and builds a flat bounded structural tape in a single pass, using zero-allocation inline duplicate-key checks for small objects (`<= 8` members) and promoting to a hash table on larger objects so skipping nested objects/arrays is O(1) per sibling. `JsonDocument` is single-owner (`destroy()` idempotent under `-gc none`).
- **Decoded Key Identity Rule:** Duplicate-key detection (`.reject` vs `.last_wins`), `JsonView.get(key)`, `validate_against_schema`, `decode[T]`, and `.sorted_canonical` key ordering all compare and sort **unescaped decoded UTF-8 byte sequences** (with zero Unicode normalization). Thus `{"\u0061":1,"a":2}` fails with `err_duplicate_key` (`30212`) under `.reject`, and resolves `"a"` to `2` under `.last_wins`.
- `(d &JsonDocument) root() !JsonView`, `(d JsonDocument) root_view() !JsonView`, `token_count() int`
  - `root_view()` is an additive value-receiver equivalent of `root()` that avoids taking `&d` at the call site, preventing V 0.5.3 escape-analysis `memdup` leaks when returning `helper(v)` alongside `defer { d.destroy() }` under `-gc none`.
- `JsonView` (0 heap, borrowed from both `&JsonDocument` and the original `input []u8`; `input` must remain alive and immutable while `doc` or any `JsonView` is used, including across concurrent read-only threads; `is_valid()` checks initialization only and is NOT a stale-pointer detector):
  - `kind() ValueKind`, `is_valid() bool`, `len() int`
  - `get(key string) ?JsonView` (for objects; runs in `O(members)` time, skipping each nested sibling subtree in `O(1)` via the structural tape; under `.last_wins` returns the final matching member), `at(index int) ?JsonView` (for arrays)
  - **Numeric Conversion Separation:** Lexical JSON parsing accepts any RFC 8259 number grammar (including `0`, `-0`, and huge exponents like `1e309`). Conversion methods enforce exact target semantics:
    - `as_i64() !i64` / `as_u64() !u64` parse exact integer syntax directly without routing through `f64` (rejecting fractions, exponents, negative inputs on `as_u64`, and integer overflow; `9223372036854775808` fails `as_i64` and succeeds `as_u64`).
    - `as_f64() !f64` parses bit-exact IEEE 754 binary64 (round-to-nearest-ties-to-even) with zero heap allocations using Clinger's exact fast path, 128-bit Eisel–Lemire (`json/f64_parse.v`), and an exact decimal fallback for halfway ties, long digit strings, and subnormals; rejects overflow to `±Inf` (e.g., `1e309`) with `err_non_finite_float` (`30214`).
    - `as_bool() !bool`
  - `raw_bytes() ![]u8`, `unescape_string_into(mut dst []u8) !int`, `as_string() !string` (caller-owned heap string under `-gc none`)
- `decode[T](input []u8, limits JsonLimits, dup_policy DuplicateKeyPolicy, unknown UnknownFieldPolicy) !T` — compile-time `$for field in T.fields` decoding for structs with primitive/string fields (strict JSON types, no `"123" -> 123` coercion; on failure releases any already-allocated string fields before returning; on success caller owns any `string` fields under `-gc none`).
- `validate_against_schema(doc &JsonDocument, s &schema.Schema, unknown UnknownFieldPolicy) !` — verifies a parsed JSON object against a canonical `codec.schema.Schema` (enforcing required fields, field kinds, `max_bytes`, and `unknown` policy).

### 3. Bounded & Canonical Encoder
- `new_encoder_into(mut dst []u8, limits JsonLimits, esc EscapePolicy) !Encoder` (0 heap)
- `new_encoder(capacity int, limits JsonLimits, esc EscapePolicy) !OwnedEncoder` (single owner; `destroy()` idempotent)
- `(mut e Encoder) begin_object() !`, `end_object() !`, `begin_array() !`, `end_array() !`, `write_key(k string) !`, `write_string(s string) !`, `write_i64(v i64) !`, `write_u64(v u64) !`, `write_f64(v f64) !` (rejects `NaN`/`Inf`), `write_bool(v bool) !`, `write_null() !`, `finish() !`, `bytes_view() []u8`, `written_len() int`
  - **`write_f64` round-trip guarantees & limits:** `Encoder.write_f64` delegates formatting to pinned `vlib/strconv.f64_to_str_l` (shortest decimal digits for normal values with `n_digit = 18`, exact-value decimal rounding when a subnormal exceeds 19 decimal digits, and fixed-point decimal expansion via `fxx_to_str_l_parse`). It frees its temporary formatted string before returning under `-gc none`. Because `fxx_to_str_l_parse` expands exponents into fixed-point notation (allocating `exp + 32` temporary bytes), extreme magnitudes (`1e308`, `5e-324`) emit up to ~309 integer / ~324 fractional digits, so callers must size `dst` and `JsonLimits.max_bytes` accordingly. Output is **not** shortest-scientific or RFC 8785 (JCS) canonical JSON number formatting. Bit-exact round-trip through `JsonView.as_f64()` (including `-0.0` and `5e-324`) holds for the verified test vectors, bounded by the pinned `vlib/strconv.f64_to_str_l` implementation.
- `encode_from_view_into(mut dst []u8, view JsonView, key_order KeyOrderPolicy, limits JsonLimits, esc EscapePolicy) !int` — serializes `view` preserving source order (`.preserve`) or sorting object keys lexicographically by decoded UTF-8 bytes (`.sorted_canonical`, collapsing duplicates under `.last_wins` to their final value).
- `encode_canonical_from_view_into(mut dst []u8, view JsonView, limits JsonLimits, esc EscapePolicy) !int` — convenience wrapper calling `encode_from_view_into(..., .sorted_canonical, limits, esc)`.

## Strict RFC 8259 Guarantees

- Rejects UTF-8 BOM, invalid UTF-8, unescaped `0x00..0x1F`, lone high/low UTF-16 surrogates (`\uD800`–`\uDFFF`) and reversed pairs (`\uDC00\uD800`), leading `+` or leading zero (`01`, `-01`), trailing decimal point (`1.`), missing integer part (`.5`), `NaN`/`Infinity`, comments, trailing commas, and trailing non-whitespace bytes.
- Never silently drops or merges duplicate keys: caller must choose `.reject` or `.last_wins`.
- Note on V 0.5.3 `vlib`: V 0.5.3 ships `x.json2` (not `vlib/json`); inside this repository bare `import json` is blocked by `tools/check_imports.py`, and external consumers may alias `import codec.json as cjson` alongside `import x.json2`.
