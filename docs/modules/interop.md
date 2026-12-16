# Module `codec.interop`

Explicit C ABI boundaries, deterministic ABI version and struct-layout
negotiation, matching-allocator `ForeignBuffer`, trust-acknowledged dynamic
library loading (`ForeignHandle`), and zero-unwind C/Python/JS/WASM
marshalling (`import codec.interop`).

- **V6 Atlas Surface:** `interop` (P1, adapter)
- **Internal Imports:** `codec.schema` (Layer 1 → Layer 0)
- **External / `vlib` Imports:** `base.errors`, `memory`, `memory.layout` (plus normative C header `interop/codec_abi.h`; does NOT import `vlib/dl`, avoiding `vlib/dl` `-gc none` error-string and Windows `to_wide()` leaks)
- **Error Code Range:** `30600..30699`

## Security & Architecture Honesty

- **Published Normative C Header (`interop/codec_abi.h`):** All cross-ABI
  types (`CodecAbiDescriptor`, `CodecAbiProbeFn`, `CodecCBytesView`,
  `CodecAbiArg`, `CodecForeignCallFn`, `CodecForeignFreeFn`) use explicit
  fixed-width C types (`uint16_t`, `uint32_t`, `uint64_t`, `int32_t`,
  `const uint8_t*`, `void*`) — zero V sum types, zero `usize` (deprecated in V
  0.5.3 `-W`), and zero compiler-internal V layouts.
- **`load_native_trusted` is an ABI boundary, NOT a sandbox.** Loading a native
  shared library executes arbitrary native instructions inside the host
  process. `TrustBoundaryOptions.acknowledge_untrusted_code_not_isolated` must
  be set to `true` explicitly; otherwise `load_native_trusted` fails closed
  before calling `codec_abi_dl_open`. Symbol lookup cannot verify a plugin's C
  function signature at runtime; matching `CodecAbiProbeFn` is a trusted-plugin
  prerequisite.
- **No unwinding across ABI.** Every error converts deterministically to a
  negative `i32` `AbiStatus` code; foreign callees never receive V `IError`
  objects or panics.
- **Scope Honesty:** `codec.interop` provides the C ABI contract surface usable
  from C, Python `ctypes`, Node/JS FFI, and WASM host bindings; it does not
  embed a Python/JS/WASM runtime.

## Error Codes

```v
pub const err_invalid_policy = 30601      // .invalid_input
pub const err_uninitialized = 30602       // .invalid_input
pub const err_abi_incompatible = 30603    // .conflict
pub const err_layout_unsupported = 30604  // .unsupported
pub const err_invalid_buffer = 30605      // .invalid_input
pub const err_missing_free_fn = 30606     // .invalid_input
pub const err_closed = 30607              // .closed
pub const err_trust_not_acked = 30608     // .invalid_input
pub const err_load_failed = 30609         // .unavailable
pub const err_symbol_not_found = 30610    // .not_found
pub const err_interior_nul = 30611        // .invalid_input
pub const err_buffer_too_small = 30612    // .limit_exceeded
pub const err_limit_exceeded = 30613      // .limit_exceeded
pub const err_out_of_bounds = 30614       // .invalid_input
pub const err_foreign_call_failed = 30615 // .internal
```

## Core Types & Functions

### 1. ABI Negotiation (`AbiVersion`)
- `pub struct AbiVersion { pub: major u16; minor u16; patch u16; layout_hash u64 }` (maps 1:1 to `C.CodecAbiDescriptor` in `interop/codec_abi.h`, 16 bytes with `reserved == 0`).
- `new_abi_version(major u16, minor u16, patch u16, layout_hash u64) !AbiVersion` — rejects `major == 0`.
- `(provider AbiVersion) compatible(consumer AbiVersion) bool` — true iff `provider.major != 0`, `provider.major == consumer.major`, `provider.layout_hash == consumer.layout_hash`, and `provider.minor >= consumer.minor`.
- `(provider AbiVersion) check_compatible(consumer AbiVersion) !` — returns `err_abi_incompatible` (`30603`) on mismatch.

### 2. Schema-Derived C ABI Layout (`CAbiLayout`)
- **Supported Target ABI:** LP64 / LLP64 standard C scalar alignment (`bool` = 1-byte `uint8_t`/`_Bool` align 1, `i8`/`u8` 1/1, `i16`/`u16` 2/2, `i32`/`u32`/`f32` 4/4, `i64`/`u64`/`f64` 8/8), fields laid out in canonical ascending `field.id` order (matching `Schema`). Empty schemas are rejected with `err_layout_unsupported`.
- `c_abi_layout(s &schema.Schema) !CAbiLayout` — rejects V-managed `.string_t` and `.bytes_t` with `err_layout_unsupported` (`30604`), computes offsets/padding/stride via `memory.layout.compute_layout`, and computes the normative 64-bit FNV-1a `layout_hash` over `"radoxv.codec.cabi.v1\x00"` || per-field `(u32_be(id), u8(kind_tag), u64_be(offset), u64_be(size), u64_be(align))` || `(u64_be(size), u64_be(align), u64_be(stride))`.
- **Normative Golden:** Schema `{1:u8_t, 2:u64_t, 3:i32_t}` yields `size == 24`, `align == 8`, offsets `[0, 8, 16]`, and `layout_hash == u64(0x5aff2e12674f079a)` (`6557010239052253082`), verified against compiled GCC `sizeof`/`_Alignof`/`offsetof`.
- `(l &CAbiLayout) size_bytes() u64`, `alignment() u64`, `stride_bytes() u64`, `padding_bytes() u64`, `field_count() int`, `field_offset(index int) !u64`, `layout_hash() u64`, `destroy()`.

### 3. Matching-Allocator `ForeignBuffer`
- `pub type ForeignFreeFn = fn (ptr voidptr, len u64, ctx voidptr)` (matches `CodecForeignFreeFn`).
- `adopt_foreign_buffer(ptr voidptr, len u64, free_fn ForeignFreeFn, ctx voidptr, max_bytes u64) !ForeignBuffer`:
  - Rejects `nil` `free_fn` (`err_missing_free_fn` `30606`), `ptr == nil && len > 0` (`err_invalid_buffer` `30605`), `len > max_bytes` or `len > u64(max_int)` (`err_limit_exceeded` `30613`).
  - Failed adoption NEVER invokes `free_fn`. Zero-length buffers (`(nil, 0)` or `(nonnull, 0)`) are accepted and still invoke `free_fn(ptr, 0, ctx)` exactly once on `close()`.
- `(b &ForeignBuffer) len() u64`, `is_closed() bool`, `as_slice() ![]u8`, `copy_into(mut dst []u8) !int`
- `(mut b ForeignBuffer) close()` / `destroy()` — strictly idempotent: invokes `free_fn(ptr, len, ctx)` **exactly once** across `N >= 1` calls, then zeroes all fields and marks closed.

### 4. Dynamic Library Boundary (`ForeignHandle`)
- `pub struct TrustBoundaryOptions`:
  - `pub: acknowledge_untrusted_code_not_isolated bool` (must be `true`)
  - `pub: expected_abi AbiVersion` (mandatory and validated when `require_abi_symbol != ''`)
  - `pub: require_abi_symbol string` (optional exported C symbol implementing `CodecAbiProbeFn`: `int32_t (*)(CodecAbiDescriptor* out)`)
- `load_native_trusted(path string, opts TrustBoundaryOptions) !ForeignHandle` — validates NUL-free non-empty UTF-8 `path` (does not alter OS relative search rules), opens via `codec_abi_dl_open`, invokes `require_abi_symbol` if set, verifies `reserved == 0` and full `AbiVersion.check_compatible(opts.expected_abi)` (including all 64 bits of `layout_hash`), and closes the handle immediately on any verification error.
- `(h &ForeignHandle) is_open() bool`, `resolve_symbol(name string) !voidptr` (rejects empty/NUL-containing/non-ASCII names)
- `(mut h ForeignHandle) close() !` — idempotent; returns `err_load_failed` if OS `dlclose`/`FreeLibrary` reports failure while marking handle closed. `(mut h ForeignHandle) destroy()` calls `close()` ignoring teardown error for `defer` convenience.

### 5. Zero-Unwind C ABI Marshalling (`CBytesView`, `AbiArg`, `AbiStatus`, `CallFrame`)
- `pub struct CBytesView { pub: ptr &u8; len u64 }` (matches `CodecCBytesView`).
- `from_c_bytes(ptr &u8, len u64, max_bytes u64) ![]u8` — rejects `ptr == nil && len > 0` (`30605`), `len > max_bytes` or `len > u64(max_int)` (`30613`).
- `to_c_nul_terminated_into(src []u8, mut dst []u8) !int` — rejects interior NUL (`0x00`) with `err_interior_nul` (`30611`) and `src.len + 1 > dst.len` with `err_buffer_too_small` (`30612`), leaving `dst` untouched on error.
- `pub enum AbiStatus { ok = 0; invalid_input = -1; not_found = -2; closed = -3; conflict = -4; unavailable = -5; limit_exceeded = -6; unsupported = -7; corrupt = -8; internal = -9; canceled = -10; timeout = -11; unknown = -12 }`
- `status_from_error(err IError) AbiStatus`, `status_from_i32(raw i32) AbiStatus` (positive or unrecognized negative raw codes map to `.internal` / `.unknown`), `error_from_status(st AbiStatus) !`.
- `pub enum AbiTag { unset = 0; i32_t = 1; i64_t = 2; u32_t = 3; u64_t = 4; f32_t = 5; f64_t = 6; bytes_t = 7 }`
- `pub struct AbiArg { pub: tag u32; reserved u32; bits u64; ptr &u8 }` — 1:1 fixed C layout matching `CodecAbiArg` (24 bytes on 64-bit targets, ZERO V sum type!), with explicit constructors `arg_i32`, `arg_i64`, `arg_u32`, `arg_u64`, `arg_f32`, `arg_f64`, `arg_bytes` and checked extractors `as_i32() !i32`, `as_i64() !i64`, `as_u32() !u32`, `as_u64() !u64`, `as_f32() !f32`, `as_f64() !f64`, `as_bytes(max_bytes u64) ![]u8`.
- `pub type ForeignCallFn = fn (args &AbiArg, argc i32, out &AbiArg, ctx voidptr) i32` (matches `CodecForeignCallFn`).
- `new_call_frame(max_args int) !CallFrame` (rejects `max_args <= 0` or `max_args > max_i32`), `(mut f CallFrame) push(val AbiArg) !` (atomically rejects `.unset`/out-of-range tags, `reserved != 0`, non-empty `bytes_t` with `ptr == nil`, scalar tags with `ptr != nil`, 32-bit scalar tags with non-zero upper 32 `bits`, or a full frame), `reset()`, `len() int`, `call(func ForeignCallFn, ctx voidptr) !AbiArg` (zero-initializes `out` before call; never reads `out` if status != 0; fails closed with `err_foreign_call_failed` if `out` violates `AbiArg` tag/reserved/ptr/32-bit-bits invariants on status == 0; caller must keep any `CBytesView` backing memory and the owning `ForeignHandle` alive throughout `call()`), `destroy()`.
