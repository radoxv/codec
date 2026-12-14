# Ownership, Lifetime (`-gc none`), View Invalidation, and Error Atomicity

This document specifies the memory ownership, borrowed-view lifetime,
error-atomicity, concurrency, and `vlint` contracts for `radoxv/codec` under
both **V default GC** and **`-gc none`** (gated at 0 leaks and 0 ASan/UBSan
findings via `make lsan`).

V does not enforce compile-time affine ownership or automatic RAII destructors.
`radoxv/codec` therefore uses explicit single-owner types with idempotent
`destroy()` / `close()`, non-owning borrowed views without destructors,
bounded pre-allocation ceilings (`Limits`), static-literal `base.errors`
returns, and sanitizer-verified tests.

---

## 1. Dual-Mode Ownership Matrix (GC Default & `-gc none`)

| Category | Public types | Cleanup under `-gc none` | Copy / Concurrency rule |
| --- | --- | --- | --- |
| **Value (0 heap)** | `codec.Endianness`, `codec.Limits`, `codec.ChecksumPolicy`, `schema.SchemaVersion`, `schema.FieldKind`, `schema.FieldRequirement`, `schema.DefaultKind`, `schema.ScalarDefault`, `schema.IdPolicy`, `schema.CompatibilityDirection`, `schema.TypeEvolutionPolicy`, `schema.SchemaLimits`, `json.JsonLimits`, `json.DuplicateKeyPolicy`, `json.EscapePolicy`, `json.KeyOrderPolicy`, `json.UnknownFieldPolicy`, `json.TokenKind`, `json.Token`, `json.ValueKind`, `schema_codec.WireFormat`, `schema_codec.UnknownFieldPolicy`, `schema_codec.DeterminismPolicy`, `schema_codec.LossyPolicy`, `text.UnicodeProfile`, `text.NormalizationForm`, `text.TextLimits`, `text.CollationMode`, `text.Locale`, `text.CodepointSpan`, `text.Grapheme`, `compress.Algorithm`, `compress.Level`, `compress.DecoderState`, `compress.Limits`, `interop.AbiVersion`, `interop.AbiStatus`, `interop.AbiTag`, `interop.AbiArg` *(note: input descriptors `schema.FieldSpec` and `interop.TrustBoundaryOptions` borrow caller strings)* | None | Freely copyable; thread-safe values |
| **Non-owning view / cursor (0 heap, borrowed)** | `codec.Reader`, `codec.Writer`, `codec.FrameView`, `schema.FieldView`, `json.Tokenizer`, `json.JsonView`, `json.Encoder`, `schema_codec.UnknownFieldView`, `text.TextView`, `text.CodepointIter`, `text.GraphemeIter`, `interop.CBytesView` | **Never free or destroy** (no `destroy()` method) | Immutable views (`FrameView`, `FieldView`, `JsonView`, `UnknownFieldView`, `TextView`, `CBytesView`) are safe to share read-only while their owner lives. Mutable cursors (`Reader`, `Writer`, `Tokenizer`, `Encoder`, iterators) are thread-confined to a single goroutine/thread. |
| **Single-owner heap container** | `codec.OwnedWriter`, `codec.OwnedFrame`, `schema.Schema`, `schema.CompatibilityReport`, `schema.SchemaDiff`, `json.JsonDocument`, `json.OwnedEncoder`, `schema_codec.CompiledCodec`, `schema_codec.Record`, `schema_codec.Migration`, `text.OwnedText`, `compress.OwnedBytes` *(retains `base.resources.Lease` when budgeted)*, `compress.Compressor`, `compress.Decoder`, `compress.Dictionary`, `interop.CAbiLayout`, `interop.CallFrame` | Call `destroy()` once owned use ends (strictly idempotent; zeroes internal buffers, releases any retained `resources.Lease`, and marks invalid) | **Single owner only:** do not destroy shallow copies. Immutable-after-construction objects (`Schema`, `JsonDocument`, `CompiledCodec`, `Dictionary`, `CAbiLayout`) are safe for concurrent read-only access while alive (for `JsonDocument`, caller must keep input `[]u8` alive and immutable); destruction requires exclusive access. |
| **Foreign / OS resource handle** | `interop.ForeignBuffer`, `interop.ForeignHandle` | Call `close()` (or alias `destroy()`) once owned use ends (strictly idempotent) | **Single owner only:** `ForeignBuffer.close()` invokes the caller-supplied matching `ForeignFreeFn` **exactly once** across `N >= 1` calls (never V `free()`). `ForeignHandle.close() !` invokes `codec_abi_dl_close()` at most once; callers must ensure no resolved symbol pointer is used after `close()`. |
| **Owned error & string returns** | `IError` from any `!` API; `[]u8` / `string` returned by `encode_*`, `as_string()`, `fingerprint_hex()`, `serialize()` | Release errors with `errors.destroy_error(err)` (static-literal errors are safe to pass to `destroy_error`). Free owned `string`/`[]u8` returns or prefer `*_into` / `OwnedBytes` / `OwnedText` wrappers. | Single owner; avoid returning unfreed temporaries inside loops (`mem-loop-alloc`, `mem-or-err-leak`). |

---

## 2. Explicit Lifetime & View Invalidation Rules

1. **Borrowed views carry no runtime generation tag:**
   - `codec.FrameView` borrows bytes from the input `[]u8` or `codec.Reader` buffer; invalid once that buffer is mutated or freed.
   - `schema.FieldView` borrows name strings from its owning `schema.Schema`; invalid after `schema.destroy()`.
   - `json.JsonView` borrows the structural tape from `json.JsonDocument` **and** the raw input `[]u8`; invalid after `doc.destroy()` or once the input slice is mutated or freed.
   - `text.TextView` and `text.Grapheme` borrow UTF-8 bytes from the input `string`/`[]u8` (or `OwnedText`); invalid once that backing buffer is mutated or freed.
   - `interop.CBytesView` and `ForeignBuffer.as_slice()` borrow foreign memory; invalid immediately upon `ForeignBuffer.close()`.
2. **Pre-allocation ceiling before reading untrusted lengths:**
   - `codec.read_frame_from`, `codec.Reader.read_length_prefixed_view`, `json.parse`, `schema_codec.decode_record`, `text.normalize`, and `compress.decode` validate declared lengths and nesting depths against explicit `Limits` **before** allocating output buffers. A malicious 4 GiB length header fails immediately with `err_limit_exceeded` and 0 bytes allocated for the payload.
3. **Matching-allocator rule for `interop.ForeignBuffer`:**
   - `adopt_foreign_buffer` requires a non-nil `ForeignFreeFn`. `radoxv/codec` never calls V's `free()` on memory allocated by C, Python, JS, or WASM hosts.
4. **Honest non-isolation boundary for `interop.ForeignHandle`:**
   - `load_native_trusted` is an ABI boundary, not a sandbox. Loading untrusted native code executes arbitrary instructions in the host process address space. `TrustBoundaryOptions.acknowledge_untrusted_code_not_isolated` must be set to `true` explicitly; otherwise `load_native_trusted` fails closed before calling `dl.open`.
5. **Peak & live budget retention in `codec.compress`:**
   - `decode_with_budget` reserves both scratch/working capacity (`scratch_lease`, released before returning) and live output capacity (`output_lease`, **transferred into the returned `OwnedBytes`** and held until `OwnedBytes.destroy()`). On any failure, all leases roll back so `budget.used()` returns to its exact pre-call value.

---

## 3. Error Atomicity Matrix

| Module | Operations | Observable state on error |
| --- | --- | --- |
| `codec` | `Reader.read_*`, `Reader.skip`, `Reader.seek`, `read_next_frame` | `Reader.position()` is completely unchanged on every error (including truncated multi-byte reads, varint overflow, invalid UTF-8, or bad CRC32C). |
| `codec` | `Writer.write_*`, `OwnedWriter.write_*`, `encode_frame_into` | `written_len()` and destination bytes are completely unchanged on space/limit/overlap/UTF-8 error. |
| `codec` | `read_frame_from[R]`, `write_frame_to[W]` *(streaming transport I/O — NOT rollback-atomic)* | Cannot unread consumed reader bytes or retract written sink bytes; frees partial buffers and boxed `io.Eof` cleanly with 0 leaks. |
| `codec.schema` | `new_schema`, `of[T]`, `compatible`, `diff` | No leaked partial buffers; source `Schema` instances are never mutated. |
| `codec.json` | `Tokenizer.next`, `parse`, `decode[T]`, `Encoder.write_*`, `encode_from_view_into` | `Tokenizer` cursor offset/depth unchanged on error; `Encoder` written length and `dst` bytes unchanged on space/depth/NaN/state error; `decode[T]` frees partial strings on error. |
| `codec.schema_codec` | `compile`, `encode_record_into`, `decode_record`, `plan_migration`, `Migration.apply` | Destination buffer `dst` untouched on limit/space/schema error; source `Record` unchanged on failed migration; no partial heap leaks. |
| `codec.text` | `view`, `slice_bytes`, `graphemes_with_profile`, `normalize_into`, `normalize`, `normalize_into_with_profile`, `normalize_with_profile`, `parse_locale`, `Locale.compare` | `dst` untouched on `normalize_into*` limit/space/policy error; invalid UTF-8, `.unset` profile, or mid-codepoint offsets leave views/iterators uncreated. |
| `codec.compress` | `encode`, `encode_into`, `decode`, `decode_with_budget`, `decode_into`, `Compressor.write`, `Decoder.feed`/`read`/`finish`, `train_dictionary` | `encode_into` leaves `dst` untouched on error; `decode_with_budget` rolls back all `resources.Lease` charges; `decode_into` and streaming `Decoder` cannot retract bytes already emitted incrementally before a late checksum failure — `Decoder` transitions to `.failed` preserving accurate `bytes_in()`/`bytes_out()` counters. |
| `codec.interop` | `adopt_foreign_buffer`, `load_native_trusted`, `resolve_symbol`, `c_abi_layout`, `to_c_nul_terminated_into`, `CallFrame.push` | `dst` untouched on NUL/space error; `load_native_trusted` closes handle before returning if ABI probe fails; `CallFrame` argument count unchanged on limit/tag error; `ForeignBuffer` never calls `free_fn` on failed adoption. |

---

## 4. Semantic `vlint` Policy & V 0.5.3 `-gc none` Invariants

[`vlint.toml`](../vlint.toml) sets `gc_none = true` and `v_version = "0.5.3"` and lists rule severities by semantic ID in the build, FFI, and memory sections:
- **No unbounded slice growth in loops (`mem-loop-alloc`, `mem-append-uncapped-alloc`):** pre-size output capacities upfront or write into fixed-capacity buffers.
- **No `IError` leaks (`mem-or-err-leak`):** every `or {}` block frees owned errors via `errors.destroy_error(err)` unless propagating them. For empty `vlib` error structs (`io.Eof{}`), V 0.5.3 `IError.free()` causes an 8-byte ASan read on a 1-byte allocation — free `io.Eof{}` exclusively via `unsafe { free(err._object) }` before smartcasting.
- **No non-NUL-terminated `tos` views to C (`ffi-tos-c-call-hazard`):** pass explicit `(ptr, len)` `CBytesView` pairs across C ABI boundaries or copy via `interop.to_c_nul_terminated_into`.
- **No `vlib` C symbol redeclarations or pointer ABI mismatches (`ffi-c-fn-vlib-conflict`, `ffi-int-ptr-abi`):** `interop/codec_abi.h` uses `codec_abi_*` prefixed static inline helpers with OS-scoped `#flag` directives and exact `i32`/`u32`/`u64`/`voidptr` widths.
- **Pinned V 0.5.3 compiler workarounds (upstream tracked):**
  - Isolate narrow-scalar Result unwraps (`!u8`, `!u16`, `!u32`, `!i16`, `!i32`, `!bool`) in `mut &T` helper functions when stack-allocated owning structs with `defer destroy()` are live in the same scope to avoid `call_provenance_borrow` `memdup` leaks under `-gc none` (`vlang/v#33658`).
  - Never slice fixed stack arrays (`tmp[..]`) inside loops (allocates a 48-byte `v3_heap_array` descriptor per iteration under `-gc none`); allocate a single `[]u8` buffer outside the loop and free it once.
  - Avoid `os.stat` (`vlang/v#33522`) and `vlib/dl` (`vlang/v#33659` `to_wide()` + Unix `dlerror` leaks); `interop/codec_abi.h` frees Windows `MultiByteToWideChar` buffers explicitly on every path.
  - Do not wrap `vlib/compress/*` or `vlib/crypto/sha256` directly: empirical LSan probes on V 0.5.3 confirm internal `-gc none` leaks in those `vlib` modules.
