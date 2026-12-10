# Module `codec.text`

Pinned Unicode **16.0.0** text primitives: validated UTF-8 `TextView` with
codepoint-boundary enforcement, UAX #29 extended grapheme cluster segmentation,
complete UCD 16.0.0 UAX #15 normalization (`.nfc`, `.nfd`, `.nfkc`, `.nfkd`),
and explicit `Locale`-parameterized comparison (`import codec.text`).

- **V6 Atlas Surface:** `text` (P2)
- **Internal Imports:** none (Layer 0)
- **External / `vlib` Imports:** `base.errors`, `memory`, `kernels.bytes`
- **Error Code Range:** `30400..30499`

## Constants & Error Codes

```v
pub const unicode_version = '16.0.0'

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
- `pub struct OwnedText` — single-owner UTF-8 buffer returned by `normalize` (`as_view() !TextView`, `as_str() string`, `destroy()`).

### 2. UAX #29 Extended Grapheme Clusters (`GraphemeIter`)
- `pub struct Grapheme { pub: start int; end int }` with `(g Grapheme) byte_len() int` and `(g Grapheme) slice_of(tv TextView) !TextView`.
- `(tv TextView) graphemes() GraphemeIter` (`next() ?Grapheme`) — native V iterator implementing UAX #29 rules **GB1–GB13** (including **GB9c** Indic Conjunct Break Linker + Consonant clusters, **GB11** `Extended_Pictographic Extend* ZWJ × Extended_Pictographic`, **GB12/GB13** odd/even `Regional_Indicator` pairs, Hangul L/V/T/LV/LVT syllables, `Extend`/`ZWJ`/`SpacingMark`/`Prepend`, and CRLF/Control breaks) over static UCD 16.0.0 property tables (`text/unicode_tables.v`).

### 3. Complete UCD 16.0.0 UAX #15 Normalization (`normalize` / `normalize_into`)
- `normalize_into(input TextView, form NormalizationForm, mut dst []u8, limits TextLimits) !int` (error-atomic: `dst` is untouched on limit/space/policy error)
- `normalize(input TextView, form NormalizationForm, limits TextLimits) !OwnedText`
- Uses complete static binary-searched UCD 16.0.0 tables generated from official Unicode 16.0.0 data (full `CCC` table, full recursive canonical & compatibility decompositions, full canonical composition pairs excluding UCD Composition Exclusions, and algorithmic Hangul `L+V` and `LV+T` composition/decomposition across `U+AC00..U+D7A3`), differentially verified against Python's UCD 16.0.0 `unicodedata.normalize` across the entire Unicode codespace `U+0000..U+10FFFF`!
- Enforces `limits.max_combining_run` (accepting runs `<= max_combining_run`, rejecting `> max_combining_run`) and `limits.max_output_bytes`. Guarantees strict idempotence: `normalize(normalize(x, f), f) == normalize(x, f)`.

### 4. Explicit `Locale` & Honest Collation Scope
- `parse_locale(tag string) !Locale` — validates strict BCP 47 primary language subtag (2–3 ASCII letters, e.g. `"und"`, `"en"`, `"tr"`, `"az"`, `"de"`) with optional `-Script` (4 letters) and `-REGION` (2 letters or 3 digits); rejects malformed tags and empty strings.
- `(l Locale) tag() string` and `(l Locale) language() string` return **owned cloned strings** under `-gc none` (callers must free them when no longer needed); `(l Locale) is_language(lang string) bool` checks the primary language subtag (ASCII case-insensitive) with **zero heap allocation**.
- `(l Locale) compare(a TextView, b TextView, mode CollationMode) !int` — returns `-1`, `0`, or `1`.
  - `.codepoint_binary`: exact Unicode scalar value order.
  - `.ascii_case_fold`: locale-independent ASCII case folding (`'A'..'Z' -> 'a'..'z'`).
  - `.turkic_case_fold`: Turkic dotted/dotless I folding (`'I'` ↔ `'ı'` U+0131, `'İ'` U+0130 ↔ `'i'`) when `l.language() == 'tr'` or `'az'`; fails closed with `err_invalid_policy` for non-Turkic locales so locale semantics are never silently misapplied.
- **Honest scope boundary:** Visually confusable codepoints across scripts (e.g., Latin `'a'` `U+0061` vs Cyrillic `'а'` `U+0430`) are **never** treated as equal. Full CLDR language-tailored collation (UCA) and ICU locale databases require an external ICU adapter and are explicitly out of scope for `codec.text` `0.1.0`.
