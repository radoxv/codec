# Module `codec.text`

Pinned Unicode **16.0.0** (frozen legacy default) and **18.0.0** (via compact
override tables) text primitives: validated UTF-8 `TextView` with
codepoint-boundary enforcement, UAX #29 extended grapheme cluster segmentation,
complete UAX #15 normalization (`.nfc`, `.nfd`, `.nfkc`, `.nfkd`) with pure-ASCII
and `Quick_Check == Yes` fast paths, and explicit `Locale`-parameterized
comparison (`import codec.text`).

- **V6 Atlas Surface:** `text` (P2)
- **Internal Imports:** none (Layer 0)
- **External / `vlib` Imports:** `base.errors`, `memory`, `kernels.bytes`
- **Error Code Range:** `30400..30499`

## Constants & Error Codes

```v
pub const unicode_version = '16.0.0' // frozen default profile version

pub const err_invalid_policy = 30401         // .invalid_input
pub const err_invalid_limits = 30402         // .invalid_input
pub const err_uninitialized = 30403          // .invalid_input
pub const err_invalid_utf8 = 30404           // .invalid_input
pub const err_not_char_boundary = 30405      // .invalid_input
pub const err_out_of_bounds = 30406          // .invalid_input
pub const err_limit_exceeded = 30407         // .limit_exceeded
pub const err_buffer_too_small = 30408       // .limit_exceeded
pub const err_invalid_locale = 30409         // .invalid_input
pub const err_combining_run_exceeded = 30410 // .limit_exceeded
```

## Explicit Policies & Limits

- `pub enum UnicodeProfile { unset u16_0 u18_0 }`
  - Zero value `.unset` fails closed with `err_invalid_policy` (`30401`).
  - `(p UnicodeProfile) validate() !`
  - `(p UnicodeProfile) version() !string` — returns static literal `'16.0.0'` or `'18.0.0'` (0 heap allocations).
  - `(p UnicodeProfile) table_hash() ![32]u8` and `(p UnicodeProfile) table_hash_hex() !string` — canonical FIPS 180-4 SHA-256 digest of `p`'s effective UCD tables and GB9c rule tag (0 heap allocations; `.u16_0` and `.u18_0` are distinct and verified against live table hashing in tests).
  - `(p UnicodeProfile) combining_class(cp u32) !int` — returns UCD `Canonical_Combining_Class` (`0..254`) for `cp` under `p` (`0` for non-combining, unassigned, surrogate, or `> 0x10FFFF`).
  - `(p UnicodeProfile) is_combining_mark(cp u32) !bool` — reports whether `cp` has Unicode `General_Category` in `{Mn, Mc, Me}` under `p`.
- `pub enum NormalizationForm { unset nfc nfd nfkc nfkd }`
- `pub enum CollationMode { unset codepoint_binary ascii_case_fold turkic_case_fold }`
- `pub struct TextLimits`:
  - `pub: max_output_bytes u64` (> 0)
  - `pub: max_combining_run int` (> 0; counts consecutive decomposed non-starter codepoints with `CCC > 0` and rejects runs strictly exceeding `max_combining_run` with `err_combining_run_exceeded` `30410` — an explicit anti-DoS cap, NOT UAX #15 Stream-Safe CGJ insertion)
  - `validate() !` fails closed on zero value.

## Core Types & Functions

### 1. Validated UTF-8 `TextView` & `OwnedText`
- `pub struct TextView` — non-owning view of strictly validated RFC 3629 UTF-8 bytes (0 heap; no `destroy()`; zero value has `is_valid() == false`).
- `view(input string) !TextView` / `view_bytes(input []u8) !TextView` — validates via `kernels.bytes.validate_utf8`.
- `(tv TextView) is_valid() bool`, `byte_len() int`, `codepoint_count() int`, `is_char_boundary(offset int) bool`, `as_str() string`, `as_bytes() []u8`
- `(tv TextView) slice_bytes(start int, end int) !TextView` — rejects `start < 0`, `end < start`, or `end > byte_len()` with `err_out_of_bounds` (`30406`), and rejects in-range mid-codepoint offsets with `err_not_char_boundary` (`30405`).
- `(tv TextView) find(needle TextView) ?int` — returns exact UTF-8 byte offset using `kernels.bytes.find` anchor, or `none`.
- `(tv TextView) codepoints() CodepointIter` (`next() ?CodepointSpan`) — native V iterator (`for cp in tv.codepoints()`).
- `pub struct OwnedText` — single-owner UTF-8 buffer returned by `normalize` / `normalize_with_profile` (`as_view() !TextView`, `as_str() string`, `as_bytes() []u8`, `destroy()`).

### 2. UAX #29 Extended Grapheme Clusters (`GraphemeIter`)
- `pub struct Grapheme { pub: start int; end int }` with `(g Grapheme) byte_len() int` and `(g Grapheme) slice_of(tv TextView) !TextView`.
- `(tv TextView) graphemes() GraphemeIter` (`next() ?Grapheme`) — native V iterator frozen to `.u16_0` (UAX #29 16.0.0 rules **GB1–GB13**, `1,093/1,093` `GraphemeBreakTest.txt` 16.0.0).
- `(tv TextView) graphemes_with_profile(profile UnicodeProfile) !GraphemeIter` — profile-aware UAX #29 iterator supporting `.u16_0` and `.u18_0` (using a zero-lookup ASCII fast path, a shared compact 2-level paged property table in `text/grapheme_dfa.v` for `U+0000..U+1FFFF` with algorithmic Hangul and UCD Plane 14 delegation, and flat 32-stride DFA state tables for both profiles, plus the updated UAX #29 18.0.0 GB9c rule `\p{InCB=Linker} \p{InCB=Extend}* × \p{InCB=Consonant}`, verified `853/853` against `GraphemeBreakTest.txt` 18.0.0). Fails closed on uninitialized `TextView` (`err_uninitialized`) or `.unset` profile (`err_invalid_policy`).

### 3. Complete UCD 16.0.0 / 18.0.0 UAX #15 Normalization (`normalize*`)
- `normalize_into(input TextView, form NormalizationForm, mut dst []u8, limits TextLimits) !int` (frozen `.u16_0` default; error-atomic: `dst` is untouched on any error)
- `normalize(input TextView, form NormalizationForm, limits TextLimits) !OwnedText` (frozen `.u16_0` default)
- `normalize_into_with_profile(input TextView, form NormalizationForm, profile UnicodeProfile, mut dst []u8, limits TextLimits) !int` (error-atomic)
- `normalize_with_profile(input TextView, form NormalizationForm, profile UnicodeProfile, limits TextLimits) !OwnedText`
- Uses the frozen static binary-searched UCD 16.0.0 base tables (`text/unicode_tables.v`), compact UCD 16.0.0 `Quick_Check` tables (`text/unicode_quick_check.v`), and sorted non-overlapping UCD 18.0.0 override tables with explicit negative entries and a profile-specific compatibility decomposition pool (`text/unicode_u18_overrides.v`).
- **Fast paths with bit-exact parity:**
  1. Pure ASCII inputs (`kernels.bytes.is_ascii`) copy directly with 0 `[]u32` allocations (0 heap allocations in `normalize_into*`) after validating policies and `max_output_bytes`.
  2. Non-ASCII inputs bypass full decomposition/reordering/composition ONLY when every codepoint has `Quick_Check == Yes` (never `Maybe` or `No`), `CCC` is non-decreasing across every combining run, and both decomposed combining-run and decomposed codepoint ceilings are provably within `limits`. Any tight-limit boundary or `Maybe`/`No` falls back cleanly to the full UAX #15 pipeline so output bytes and error precedence stay bit-for-bit identical.
- Verified against the complete official Unicode 16.0.0 (`19,965` vectors + `1,094,979` unlisted CPs = `4,779,216` assertions) and Unicode 18.0.0 (`20,171` vectors + `1,094,910` unlisted CPs = `4,783,060` assertions) `NormalizationTest.txt` suites with 0 failures.
- Enforces `limits.max_combining_run` (accepting runs `<= max_combining_run`, rejecting `> max_combining_run`) and `limits.max_output_bytes`. Guarantees strict idempotence: `normalize(normalize(x, f), f) == normalize(x, f)`.

### 4. Explicit `Locale` & Honest Collation Scope
- `parse_locale(tag string) !Locale` — validates strict BCP 47 primary language subtag (2–3 ASCII letters, e.g. `"und"`, `"en"`, `"tr"`, `"az"`, `"de"`) with optional `-Script` (4 letters) and `-REGION` (2 letters or 3 digits); rejects malformed tags and empty strings.
- `(l Locale) tag() string` and `(l Locale) language() string` return **owned cloned strings** under `-gc none` (callers must free them when no longer needed); `(l Locale) is_language(lang string) bool` checks the primary language subtag (ASCII case-insensitive) with **zero heap allocation**.
- `(l Locale) compare(a TextView, b TextView, mode CollationMode) !int` — returns `-1`, `0`, or `1`.
  - `.codepoint_binary`: exact Unicode scalar value order.
  - `.ascii_case_fold`: locale-independent ASCII case folding (`'A'..'Z' -> 'a'..'z'`).
  - `.turkic_case_fold`: Turkic dotted/dotless I folding (`'I'` ↔ `'ı'` U+0131, `'İ'` U+0130 ↔ `'i'`) when `l.language() == 'tr'` or `'az'`; fails closed with `err_invalid_policy` for non-Turkic locales so locale semantics are never silently misapplied.
- **Honest scope boundary:** Visually confusable codepoints across scripts (e.g., Latin `'a'` `U+0061` vs Cyrillic `'а'` `U+0430`) are **never** treated as equal. Full CLDR language-tailored collation (UCA) and ICU locale databases require an external ICU adapter and are explicitly out of scope for `codec.text`.
