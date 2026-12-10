# Module `codec.schema`

Authoritative schema descriptors, compile-time struct reflection, canonical
order-independent SHA-256 fingerprinting, structural diffs, and directional
schema compatibility checking (`import codec.schema`).

`codec.schema` is the sole owner of `Schema` across `radoxv/codec`.
`codec.json`, `codec.schema_codec`, and `codec.interop` consume `&schema.Schema`
directly without defining duplicate schema types.

- **V6 Atlas Surface:** `schema` (P1)
- **Internal Imports:** none (Layer 0)
- **External / `vlib` Imports:** `base.errors`, `base.validate`, `kernels.bytes`
- **Error Code Range:** `30100..30199`

## Error Codes

```v
pub const err_invalid_policy = 30101    // .invalid_input
pub const err_invalid_limits = 30102    // .invalid_input
pub const err_invalid_version = 30103   // .invalid_input
pub const err_invalid_name = 30104      // .invalid_input
pub const err_invalid_field = 30105     // .invalid_input
pub const err_duplicate_id = 30106      // .conflict
pub const err_duplicate_name = 30107    // .conflict
pub const err_limit_exceeded = 30108    // .limit_exceeded
pub const err_uninitialized = 30109     // .invalid_input
pub const err_out_of_bounds = 30110     // .invalid_input
pub const err_unsupported_type = 30111  // .unsupported
```

## Core Types

- `pub struct SchemaVersion { pub: major u32; minor u32; patch u32 }` — zero value `0.0.0` fails `validate()` with `err_invalid_version`.
- `pub struct SchemaLimits { pub: max_fields int; max_name_bytes int }` — both fields must be `> 0`; zero value fails closed.
- **Stable numeric `FieldKind` tags (`0.1.0` — scalar + binary/string; lists deferred until post-`0.1.0` so every schema field is 100% encodable in every adapter):**
  ```v
  pub enum FieldKind {
      unset    = 0
      bool_t   = 1
      i8_t     = 2
      i16_t    = 3
      i32_t    = 4
      i64_t    = 5
      u8_t     = 6
      u16_t    = 7
      u32_t    = 8
      u64_t    = 9
      f32_t    = 10
      f64_t    = 11
      bytes_t  = 12
      string_t = 13
  }
  ```
- **Stable numeric `FieldRequirement` tags:**
  ```v
  pub enum FieldRequirement {
      unset      = 0
      required   = 1
      optional   = 2
      deprecated = 3
  }
  ```
- `pub enum DefaultKind { none_default = 0; bool_val = 1; i64_val = 2; u64_val = 3; f64_val = 4 }`
- `pub struct ScalarDefault { pub: kind DefaultKind; bool_v bool; i64_v i64; u64_v u64; f64_v f64 }` (0 heap; validated for exact kind compatibility, target integer width range, and finite `f64_v` — `NaN`/`Inf` rejected with `err_invalid_field`).
- **Validated V 0.5.3 custom attribute for compile-time reflection (`-W` clean):**
  ```v
  @[attribute]
  pub struct FieldId {
  pub:
      id int
  }
  ```
  Consumers annotate fields with `@[schema.FieldId: 10]` (or `@[FieldId: 10]` inside module `schema`) and optionally V's builtin `@[optional]`.
- `pub enum IdPolicy { unset explicit_attr_only declaration_order_1based }`
- `pub enum CompatibilityDirection { unset backward forward full }`
- `pub enum TypeEvolutionPolicy { unset exact_only allow_widening }`
- `pub struct FieldSpec`:
  - `pub: id u32` (must be `> 0`)
  - `pub: name string` (non-empty valid UTF-8, no ASCII control bytes `0x00..0x1F`/`0x7F`, length `<= limits.max_name_bytes`)
  - `pub: kind FieldKind` (must not be `.unset`)
  - `pub: requirement FieldRequirement` (must not be `.unset`)
  - `pub: default_val ScalarDefault` (if `kind != .none_default`, must match `FieldSpec.kind` and valid range)
  - `pub: max_bytes u64` (MUST be `0` unless `kind in {.bytes_t, .string_t}`; non-zero on scalar fields fails closed with `err_invalid_field`)
- `pub struct FieldView` — non-owning read-only descriptor view (valid while owning `Schema` lives).
- `pub struct Schema` — immutable after construction; internally stores fields in canonical ascending `id` order; single owner; call `destroy()` idempotently under `-gc none`.
- `pub struct CompatibilityIssue` / `pub struct CompatibilityReport` (`is_compatible() bool`, `issue_count() int`, `issue_at(i int) !CompatibilityIssue`, `destroy()`).
- `pub struct SchemaDiff` (`added_ids() []u32`, `removed_ids() []u32`, `changed_ids() []u32` — borrowed views valid until `diff.destroy()` — `is_empty() bool`, `destroy()`).

## Key Functions

- `new_schema(name string, version SchemaVersion, fields []FieldSpec, limits SchemaLimits) !Schema`
- `of[T](name string, version SchemaVersion, id_policy IdPolicy, limits SchemaLimits) !Schema` — compile-time `$for field in T.fields` reflection supporting `@[schema.FieldId: N]` and `@[optional]`. Maps `bool`, `i8..i64`, `u8..u64`, `f32`, `f64`, `[]u8`, `string`. Fails closed with `err_unsupported_type` on unsupported field types (pointers, maps, non-`u8` slices, nested structs, channels) and `err_invalid_field` on missing/invalid/zero `@[schema.FieldId: N]` when `id_policy == .explicit_attr_only`.
- `(s &Schema) name() string`, `version() SchemaVersion`, `field_count() int`, `is_valid() bool`
- `(s &Schema) field(name string) ?FieldView`, `field_by_id(id u32) ?FieldView`, `field_at(index int) !FieldView` (iterates in canonical ascending `id` order)
- `(s &Schema) fingerprint() ![32]u8`, `fingerprint_u64() !u64`, `fingerprint_hex_into(mut dst []u8) !int`, `fingerprint_hex() !string`
- `(s &Schema) compatible(old &Schema, direction CompatibilityDirection, evo TypeEvolutionPolicy) !CompatibilityReport`
- `(s &Schema) diff(old &Schema) !SchemaDiff`
- `validate_schema_report(s &Schema, mut report validate.Report) !` — emits structured `base.validate.Violation` entries without mutating `s`.

## Normative Canonical Fingerprint & Structural Compatibility Rules

- **Byte-Exact Canonical Fingerprint (FIPS 180-4 SHA-256, 0 heap allocations):**
  Preimage bytes (big-endian integers, length-prefixed UTF-8):
  1. Domain prefix: `"radoxv.codec.schema.v1\x00"` (23 bytes)
  2. `u32_be(name.len)` || `name` bytes
  3. `u32_be(version.major)` || `u32_be(version.minor)` || `u32_be(version.patch)`
  4. `u32_be(field_count)`
  5. For each field in strictly ascending `id` order:
     `u32_be(id)` || `u32_be(field.name.len)` || `field.name` || `u8(kind)` || `u8(requirement)` || `u64_be(max_bytes)` || `u8(default_val.kind)` || (if `default_val.kind != 0`: `u64_be(canonical_bits)`, with `-0.0` normalized to `+0.0`).
  - `fingerprint_u64()` extracts `bytes[0..8]` as little-endian `u64`.
  - **Normative Golden:** Schema `'Reading'` (`v1.0.0`, `{1:'sensor_id':u64_t:required, 2:'reading':f64_t:required}`) hashes to `9c1d09811583de15f566109b28ae7c272a1e478be3c2064c5c942f63df1e88d1` (`fingerprint_u64 == 1575841048008662428`).
- **Structural/Value Compatibility Semantics (`Schema.compatible`):**
  `Schema.compatible` evaluates **structural/value compatibility** (independent of any specific wire encoding's tag/unknown-field rules; wire-format adapters verify their own format-specific rules in `codec.schema_codec` / `codec.json`).
  - **Widening (when `evo == .allow_widening`):** allows `i8 -> i16 -> i32 -> i64`, `u8 -> u16 -> u32 -> u64`, and `f32 -> f64` in the **reader-widens-writer** direction ONLY:
    - Under `.backward` (new reads old): widening `old -> new` is **compatible** (every old value fits in new).
    - Under `.forward` (old reads new): widening `old -> new` is **incompatible** (new values may overflow old!).
    - Under `.full`: widening `old -> new` is **incompatible** (must satisfy both `.backward` and `.forward`).
  - **Requirement transitions:**
    - `.backward` (new reads old): adding a `.required` field without a `ScalarDefault` is incompatible; tightening `.optional`/`.deprecated` -> `.required` without a `ScalarDefault` is incompatible; relaxing `.required` -> `.optional`/`.deprecated` or tightening `max_bytes` (`new.max_bytes > 0 && (old.max_bytes == 0 || new.max_bytes < old.max_bytes)`) is checked explicitly (tightening `max_bytes` is backward-incompatible!).
    - `.forward` (old reads new): removing an old `.required` field without a `ScalarDefault` is incompatible; removing `.optional`/`.deprecated` fields is compatible; loosening `max_bytes` (`old.max_bytes > 0 && (new.max_bytes == 0 || new.max_bytes > old.max_bytes)`) is forward-incompatible.
    - `.full`: both `.backward` and `.forward` must hold.
