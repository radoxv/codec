# Module `codec.compress`

Bounded, streaming, standard-interoperable compression and decompression with
hard anti-decompression-bomb limits, optional `base.resources.Budget` memory
accounting, and verified prefix dictionaries (`import codec.compress` or
`import codec.compress as ccomp`).

- **V6 Atlas Surface:** `compress` (P2)
- **Internal Imports:** `codec` (Layer 1 → Layer 0)
- **External / `vlib` Imports:** `base.errors`, `base.resources`, `memory`, `kernels.bits`, `kernels.bytes`
- **Error Code Range:** `30500..30599`

## Why Pure-V Standard Implementations (No `vlib/compress/*` Wrapper)

Empirical ASan/LSan probes under V 0.5.3 `-gc none` confirmed internal memory
leaks in `vlib/compress/{deflate,zlib,gzip,snappy,lz,zstd}` (including a
64-byte module-init `_vinit` leak in `vlib/compress.deflate` and unfreed
context/slice allocations in `vlib/compress.zstd`). Because `radoxv/codec`
requires **0 leaks under `-gc none` + LSan** and zero external C dependencies
across Linux and Windows, `codec.compress` implements **five standard,
widely interoperable wire formats** directly in leak-free pure V — inventing
**zero** custom compression formats:

1. **`.deflate`** — RFC 1951 raw DEFLATE (stored, fixed Huffman, and dynamic Huffman inflate; bounded-memory 32 KiB circular-window LZ77 with precomputed fixed-Huffman tables, greedy `.fast` and lazy-matching `.balanced` modes, plus `.balanced` multi-block stored fallback for incompressible streams).
2. **`.zlib`** — RFC 1950 zlib container (CMF/FLG header verification + RFC 1951 DEFLATE + Adler-32 checksum).
3. **`.gzip`** — RFC 1952 gzip container (header validation + RFC 1951 DEFLATE + IEEE CRC-32 + ISIZE verification).
4. **`.lz4_frame`** — Official LZ4 Frame Format v1.6.1 (magic `0x184D2204`, header/content xxHash32 checksums, independent blocks, optional 64 KiB prefix `Dictionary` with `DictID`).
5. **`.snappy_frame`** — Snappy Framing Format (`sNaPpY` stream identifier, 64 KiB chunked blocks, masked Castagnoli CRC32C via `kernels.bits.crc32c`).

## Error Codes

```v
pub const err_invalid_policy = 30501        // .invalid_input
pub const err_invalid_limits = 30502        // .invalid_input
pub const err_uninitialized = 30503         // .invalid_input
pub const err_input_too_large = 30504       // .limit_exceeded
pub const err_output_too_large = 30505      // .limit_exceeded
pub const err_ratio_exceeded = 30506        // .limit_exceeded
pub const err_memory_limit_exceeded = 30507 // .limit_exceeded
pub const err_corrupt_stream = 30508        // .corrupt
pub const err_corrupt_checksum = 30509      // .corrupt
pub const err_unexpected_eof = 30510        // .corrupt
pub const err_buffer_too_small = 30511      // .limit_exceeded
pub const err_invalid_dictionary = 30512    // .invalid_input
pub const err_dictionary_mismatch = 30513   // .conflict
pub const err_stream_finished = 30514       // .closed
pub const err_unsupported = 30515           // .unsupported
```

## Explicit Policies & Anti-Decompression-Bomb `Limits`

- `pub enum Algorithm { unset deflate zlib gzip lz4_frame snappy_frame }`
- `pub enum Level { unset store fast balanced }`
- `pub enum DecoderState { unset need_input has_output finished failed }`
- `pub struct Limits`:
  - `pub: max_input_bytes u64` (> 0)
  - `pub: max_output_bytes u64` (> 0, MUST satisfy `max_output_bytes <= max_memory_bytes`)
  - `pub: max_expansion_ratio u32` (> 0; integer ceiling `output / consumed_input`)
  - `pub: min_ratio_check_bytes u64` (MUST satisfy `min_ratio_check_bytes <= max_output_bytes`; output strictly below this threshold skips ratio check while absolute `max_output_bytes` always applies)
  - `pub: max_memory_bytes u64` (> 0; caps peak working + output allocation)
  - `pub: max_dictionary_bytes u64` (> 0, `<= 65536` for LZ4 prefix dictionaries)
  - `(l Limits) validate() !` — fails closed on zero value `Limits{}`, `max_output_bytes > max_memory_bytes`, `min_ratio_check_bytes > max_output_bytes`, or `max_dictionary_bytes > 65536`.
  - `(l Limits) check(consumed_input_bytes u64, prospective_output_bytes u64) !` — checks `consumed_input_bytes <= max_input_bytes`, `prospective_output_bytes <= max_output_bytes`, rejects `consumed_input_bytes == 0 && prospective_output_bytes > 0` with `err_corrupt_stream`, and when `prospective_output_bytes >= min_ratio_check_bytes` checks `prospective_output_bytes <= consumed_input_bytes * u64(max_expansion_ratio)` using overflow-safe arithmetic. Invoked **incrementally** before emitting any stored block, literal run, or LZ back-reference match (using cumulative *consumed* input, never crediting unconsumed trailing bytes).

## Core Types & Functions

- `pub struct OwnedBytes` — single-owner heap byte buffer (`bytes() []u8`, `len() int`, `budget_bytes() u64`, `destroy()` idempotent under `-gc none`). When produced by `decode_with_budget`, `OwnedBytes` **retains its `base.resources.Lease`** until `OwnedBytes.destroy()` releases it — ensuring live decoded allocations remain accounted against the shared `Budget`!
- `encode(data []u8, algo Algorithm, level Level, limits Limits) !OwnedBytes`
- `encode_into(mut dst []u8, data []u8, algo Algorithm, level Level, limits Limits) !int` (error-atomic: `dst` untouched on error)
- `decode(data []u8, algo Algorithm, limits Limits) !OwnedBytes`
- `decode_with_budget(data []u8, algo Algorithm, limits Limits, mut budget resources.Budget) !OwnedBytes`:
  - Reserves output buffer capacity in `budget` **before** every allocation/growth (accounting actual `out.cap`, not just `out.len`) and retains the consolidated `resources.Lease` in the returned `OwnedBytes` until `OwnedBytes.destroy()` is called.
  - Enforces `out_cap <= min(limits.max_memory_bytes, budget_remaining)` without an artificial scratch surcharge, so streams with `max_output_bytes == max_memory_bytes` succeed when `budget` fits. On any error, all leases are rolled back cleanly so `budget.used()` returns to its exact pre-call value.
- `decode_into(mut dst []u8, data []u8, algo Algorithm, limits Limits) !int` (writes into caller slice; validates full stream and checksum before returning written length; on error, caller must treat `dst` as unspecified and discard it, as documented in `docs/ownership-lifetime.md`).
- **Streaming `Compressor` & `Decoder` (Explicit EOF & Strict Trailing-Data Policy):**
  - `new_compressor(algo Algorithm, level Level, limits Limits) !Compressor` (`write(chunk []u8) !int`, `finish() !OwnedBytes`, `destroy()`)
  - `new_decoder(algo Algorithm, limits Limits) !Decoder`:
    - `feed(chunk []u8) !int` — consumes bounded input (`<= limits.max_input_bytes`) into decoder state; fails with `err_stream_finished` if already finished or failed. For `.snappy_frame`, complete framed chunks are decoded incrementally once as they arrive in `feed()`/`read()` (advancing `consumed_in`, with EOF between complete chunks valid on `finish()`). For `.deflate`, `.zlib`, `.gzip`, and `.lz4_frame`, bounded compressed input is buffered during `feed()` and decoded in a single O(N) pass on `finish()`.
    - `read(mut out []u8) !int` — drains available decoded bytes into `out` (`0` means either `need_input` or `finished`, disambiguated by `state()`). Fails with `err_stream_finished` if `state() == .failed`.
    - `finish() !` — signals EOF on the input stream, decodes/flushes any buffered stream, validates clean end-of-stream (catching truncated streams with `err_unexpected_eof`), verifies terminal checksums (`err_corrupt_checksum`), rejects trailing garbage (`err_corrupt_stream`), and transitions to `.finished` (or `.failed` on error).
    - `state() DecoderState`, `is_finished() bool`, `bytes_in() u64`, `bytes_out() u64`, `destroy()`
  - **Single-Member Policy (`0.1.0`):** Concatenated multi-member gzip/zlib/LZ4 streams and unconsumed trailing bytes after end-of-stream fail closed with `err_corrupt_stream`.
- **Verified `Dictionary` (LZ4 Frame v1.6.1 `DictID` + 64 KiB Prefix Window):**
  - `train_dictionary(samples [][]u8, max_bytes int, limits Limits) !Dictionary` — deterministic bounded frequency-ranked 4-byte/8-byte n-gram selector (bounded total training input `<= limits.max_input_bytes`, rejects empty samples or all-empty corpus with `err_invalid_dictionary`), capped at `<= min(max_bytes, limits.max_dictionary_bytes, 65536)`, computing canonical `id() u32 = xxHash32(payload, seed=0)`.
  - **Versioned Dictionary Envelope (`serialize()` / `parse_dictionary(raw []u8, limits Limits) !Dictionary`):**
    `[magic "CDCD" 4B][version 1B = 1][reserved 3B = 0][dict_id u32 LE][payload_len u32 LE][payload bytes][crc32c(header||payload) u32 LE]`. Validates magic, version, reserved zeroes, exact length (no trailing bytes), CRC32C, and recomputed `xxHash32(payload) == dict_id`. Note: the 20-byte envelope wraps the dictionary asset; the compressed wire stream itself is 100% standard LZ4 Frame v1.6.1. A 32-bit `DictID` is a compatibility selector, NOT cryptographic authentication.
  - `encode_with_dictionary(data []u8, dict &Dictionary, level Level, limits Limits) !OwnedBytes`
  - `decode_with_dictionary(data []u8, dict &Dictionary, limits Limits) !OwnedBytes` — verifies LZ4 frame header `DictID == dict.id()`, failing closed with `err_dictionary_mismatch` (`30513`) on mismatch.
