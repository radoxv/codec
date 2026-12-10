# Module `codec.schema_codec`

Schema-driven wire codecs for **Protobuf binary wire format** and **CBOR
(RFC 8949)**, deterministic canonical encoding, explicit unknown-field
handling, and explicit schema migrations (`import codec.schema_codec`).

This module implements the V6 Atlas `codec.schema` adapter surface: it compiles
the authoritative `codec.schema.Schema` into deterministic wire codecs and
never defines a second schema representation.

- **V6 Atlas Surface:** `codec.schema` (P2, adapter)
- **Internal Imports:** `codec`, `codec.schema` (Layer 1 → Layer 0)
- **External / `vlib` Imports:** `base.errors`, `memory`, `kernels.bits`, `kernels.bytes`, `math`
- **Error Code Range:** `30300..30399`

## Error Codes

```v
pub const err_invalid_policy = 30301     // .invalid_input
pub const err_invalid_limits = 30302     // .invalid_input
pub const err_uninitialized = 30303      // .invalid_input
pub const err_schema_invalid = 30304     // .invalid_input
pub const err_missing_required = 30305   // .invalid_input
pub const err_type_mismatch = 30306      // .invalid_input
pub const err_unknown_field = 30307      // .invalid_input
pub const err_corrupt_wire = 30308       // .corrupt
pub const err_limit_exceeded = 30309     // .limit_exceeded
pub const err_buffer_too_small = 30310   // .limit_exceeded
pub const err_duplicate_field = 30311    // .conflict
pub const err_non_canonical = 30312      // .corrupt
pub const err_lossy_forbidden = 30313    // .conflict
pub const err_incompatible_migration = 30314 // .conflict
pub const err_invalid_utf8 = 30315       // .invalid_input
```

## Explicit Policies

- `pub enum WireFormat { unset protobuf_wire cbor_rfc8949 }`
- `pub enum UnknownFieldPolicy { unset reject ignore preserve }`
- `pub enum DeterminismPolicy { unset standard canonical }`
- `pub enum LossyPolicy { unset forbid_lossy allow_lossy }`

## Core Types

- `pub struct UnknownFieldView { pub: source_format WireFormat; field_id u32; wire_type u8; raw []u8 }` (borrowed view valid until `Record` is overwritten or destroyed).
- `pub struct Record` — single-owner schema-tagged field collection bound to its schema `fingerprint() [32]u8`:
  - `new_record(s &schema.Schema) !Record`
  - Typed setters (clone owned bytes/strings; overwriting an existing field frees the prior owned value immediately with 0 leaks; range-check integer widths and UTF-8 / `max_bytes` before mutating): `set_bool`, `set_i64`, `set_u64`, `set_f64`, `set_bytes`, `set_string`
  - Typed accessors (no sum-type aliasing): `has(field_id u32) bool`, `get_bool(id u32) ?bool`, `get_i64(id u32) ?i64`, `get_u64(id u32) ?u64`, `get_f64(id u32) ?f64`, `get_bytes_view(id u32) ?[]u8`, `get_string_view(id u32) ?string` (borrowed views valid until overwrite or `destroy()`)
  - Unknown fields: `unknown_count() int`, `unknown_at(i int) !UnknownFieldView`, `schema_fingerprint() [32]u8`, `destroy()` (idempotent under `-gc none`).
- `pub struct CompiledCodec` — compiled binding from `&schema.Schema` + `WireFormat` + `DeterminismPolicy` + `UnknownFieldPolicy` + `codec.Limits` (single owner; `destroy()` idempotent under `-gc none`). Clones validated field metadata in canonical ascending `id` order and caches `schema_fingerprint() [32]u8`. `encode_record*` fails closed with `err_schema_invalid` if `rec.schema_fingerprint() != c.schema_fingerprint()`.
- `pub struct Migration` — explicit compiled evolution plan from `src &schema.Schema` to `dst &schema.Schema` (`is_lossy() bool`, `dropped_field_ids() []u32` [borrowed view valid until `destroy()`], `apply(old &Record) !Record`, `destroy()`). Materializes `ScalarDefault` values for added destination fields; rejects missing required destination fields without defaults with `err_missing_required`; leaves `old` completely unchanged. Under `.forbid_lossy`, `apply()` fails closed with `err_lossy_forbidden` (`30313`) if `old.unknown_count() > 0`; under `.allow_lossy`, preserved unknown fields on `old` are dropped.

## Normative Wire Format Profiles

### Protobuf Binary Wire (`.protobuf_wire`)
- **Field ID constraints (enforced at `compile()`):** `1 <= id <= 536870911` (`2^29 - 1`), excluding Protobuf reserved range `19000..19999`.
- **Exact type mapping (no ambiguity):**
  - `bool_t` → wire type `0` (`0` or `1`; values `> 1` fail with `err_corrupt_wire`).
  - `u8_t`/`u16_t`/`u32_t`/`u64_t` → wire type `0` (canonical unsigned LEB128 varint; range-checked to exact bit width on decode).
  - `i8_t`/`i16_t`/`i32_t`/`i64_t` → wire type `0` (**ZigZag** `sint32`/`sint64` canonical encoding; range-checked to exact bit width on decode).
  - `f32_t` → wire type `5` (4-byte IEEE-754 LE).
  - `f64_t` → wire type `1` (8-byte IEEE-754 LE).
  - `bytes_t` → wire type `2` (canonical varint length + raw bytes, capped by `field.max_bytes` and `limits.max_frame_bytes`).
  - `string_t` → wire type `2` (canonical varint length + strict RFC 3629 UTF-8 bytes, capped by `field.max_bytes` and `limits.max_string_bytes`).
- Deprecated group wire types (`3`, `4`) and invalid wire types (`6`, `7`) fail closed with `err_corrupt_wire`. Duplicate known fields fail closed with `err_duplicate_field`.
- Under `DeterminismPolicy.canonical`, fields are emitted in strictly ascending `field_id` order with canonical minimal varints.
- **Normative Golden:** `{1: i64(-77), 2: string("hi")}` encodes to `08 99 01 12 02 68 69`.

### CBOR (RFC 8949 Section 4.2, `.cbor_rfc8949`)
- Encodes a record as a definite-length CBOR map (major type 5) keyed by unsigned integer `field_id` (major type 0) in strictly ascending `field_id` order (which matches RFC 8949 §4.2.1 bytewise deterministic key order for minimally encoded unsigned integer keys).
- Minimal integer/length arguments: major 0 for non-negative integers, major 1 with argument `u64(-1 - v)` (overflow-safe for `min_i64`) for negative integers, major 2 for bytes, major 3 for strict UTF-8 strings, major 7 `0xf4`/`0xf5` for booleans.
- **Shortest exact IEEE-754 float encoding (RFC 8949 §4.2.1):** encodes `f32`/`f64` as binary16 (`0xf9`) when exact (e.g., `1.5` → `f9 3e 00`), binary32 (`0xfa`) when exact, else binary64 (`0xfb`); canonical quiet NaN is `f9 7e 00` and `±Inf` is `f9 7c 00` / `f9 fc 00`; `-0.0` is preserved as `f9 80 00`.
- Under `DeterminismPolicy.canonical`, decoding rejects indefinite-length items (`0x1f`) and non-minimal integer/length/float encodings with `err_non_canonical` (`30312`). Duplicate map keys always fail with `err_duplicate_field` (`30311`).
- **Normative Golden:** `{1: i64(-77), 2: string("hi"), 3: f64(1.5)}` encodes to `a3 01 38 4c 02 62 68 69 03 f9 3e 00`.

### Unknown-Field Preservation & Re-Emission
- When `unknown == .preserve`, decoded unknown fields retain their exact raw wire bytes and `source_format`.
- Re-encoding a `Record` with preserved unknown fields succeeds when `source_format == c.format` and `c.determinism == .standard` (appending preserved unknown fields cleanly) or in `.canonical` after verifying canonical well-formedness and sorting all fields by ascending `field_id`. Re-emitting preserved unknown fields into a *different* `WireFormat` fails closed with `err_incompatible_migration`.

## Key Functions

- `compile(s &schema.Schema, format WireFormat, determinism DeterminismPolicy, unknown UnknownFieldPolicy, limits codec.Limits) !CompiledCodec`
- `encode_record_into(c &CompiledCodec, rec &Record, mut dst []u8) !int`
- `encode_record(c &CompiledCodec, rec &Record) ![]u8`
- `decode_record(c &CompiledCodec, src []u8) !Record`
- `encode_struct[T](c &CompiledCodec, val T) ![]u8` — matches struct fields to `c`'s compiled schema by field name (requiring exact field count/kind parity with `schema.of[T]`).
- `decode_struct[T](c &CompiledCodec, src []u8) !T` — caller owns any decoded `string`/`[]u8` fields under `-gc none`; partial decode failures free all already-allocated fields before returning.
- `plan_migration(src &schema.Schema, dst &schema.Schema, lossy LossyPolicy, evo schema.TypeEvolutionPolicy) !Migration`
- `(m &Migration) apply(old &Record) !Record`
