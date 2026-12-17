# Module `codec`

Root module (`import codec`) providing the library version constant, explicit
byte-order and anti-DoS limit types, bounded binary `Reader` and `Writer`
cursors, canonical LEB128/ZigZag varints, and CRC32C-verified binary framing.

- **V6 Atlas Surface:** `codec` (P1)
- **Internal Imports:** none (Layer 0)
- **External / `vlib` Imports:** `base.errors`, `memory`, `kernels.bits`, `kernels.bytes`, `io`, `math`
- **Error Code Range:** `30000..30099`

## Constants & Error Codes

```v
pub const version = '0.3.1'
pub const frame_magic = [u8(`C`), `D`, `C`, `F`]!
pub const frame_header_bytes = 12
pub const frame_checksum_bytes = 4
pub const max_varint_bytes = 10

pub const err_invalid_policy = 30001       // .invalid_input
pub const err_invalid_limits = 30002       // .invalid_input
pub const err_uninitialized = 30003        // .invalid_input
pub const err_unexpected_eof = 30004       // .corrupt
pub const err_buffer_too_small = 30005     // .limit_exceeded
pub const err_limit_exceeded = 30006       // .limit_exceeded
pub const err_varint_overflow = 30007      // .corrupt
pub const err_non_canonical_varint = 30008 // .corrupt
pub const err_invalid_frame = 30009        // .corrupt
pub const err_corrupt_checksum = 30010     // .corrupt
pub const err_invalid_utf8 = 30011         // .invalid_input
pub const err_out_of_bounds = 30012        // .invalid_input
```

## Core Types

- `pub enum Endianness { unset little big }` — zero value `.unset` fails closed.
- `pub enum ChecksumPolicy { unset crc32c none_checksum }` — zero value `.unset` fails closed.
- `pub struct Limits`:
  - `pub: max_frame_bytes u64`
  - `pub: max_nesting_depth int`
  - `pub: max_elements int`
  - `pub: max_string_bytes u64`
  - `pub fn (l Limits) validate() !` — requires every field `> 0`; zero value `Limits{}` fails closed with `err_invalid_limits`.
- `pub struct Reader` — non-owning binary cursor over `[]u8` (0 heap allocations, no `destroy()`).
- `pub struct Writer` — bounded binary writer over a caller-provided mutable `[]u8` (0 heap allocations, no `destroy()`).
- `pub struct OwnedWriter` — single-owner bounded heap writer (call `destroy()` idempotently under `-gc none`).
- `pub struct FrameView` — non-owning view of a decoded frame payload (`payload []u8`, `checksum_verified bool`, `crc32c u32`).
- `pub struct OwnedFrame` — single-owner decoded frame returned by `read_frame_from` (`payload() []u8`, `checksum_verified() bool`, `destroy()`).

## Wire Format (`Frame`)

Fixed 12-byte header (little-endian), payload, and optional 4-byte Castagnoli CRC32C trailer (`kernels.bits.crc32c` over `header[0..12] || payload`):

| Offset | Size | Field |
| --- | --- | --- |
| `0` | 4 | Magic `"CDCF"` (`0x43, 0x44, 0x43, 0x46`) |
| `4` | 1 | Format version (`1`) |
| `5` | 1 | Flags (`bit 0 = 1` if CRC32C trailer is present; bits `1..7` must be `0`) |
| `6` | 2 | Reserved (`0x00, 0x00`; non-zero rejected) |
| `8` | 4 | `payload_len` (`u32` LE; checked with wide `u64` arithmetic against `min(limits.max_frame_bytes, u64(max_int - frame_header_bytes - frame_checksum_bytes))` before narrowing or allocating) |
| `12` | `payload_len` | Payload bytes |
| `12 + payload_len` | 0 or 4 | Castagnoli CRC32C (`u32` LE) when `bit 0 == 1` |

- **ChecksumPolicy / Flag Matrix (No Silent Downgrade):**
  - `checksum == .crc32c` requires `(flags & 1) == 1`; frames with `(flags & 1) == 0` fail with `err_invalid_frame` (`30009`).
  - `checksum == .none_checksum` requires `(flags & 1) == 0`; frames with `(flags & 1) == 1` fail with `err_invalid_frame` (`30009`).
  - `checksum == .unset` fails with `err_invalid_policy` (`30001`).
- **Normative Empty CRC32C Frame Golden:** `43 44 43 46 01 01 00 00 00 00 00 00 4e 27 5e 9f`.
- **Cap vs Truncation Precedence:** Header validity and `payload_len` limit checks run immediately after reading the 12-byte header and before checking payload availability or allocating, so an oversized header fails with `err_limit_exceeded` (`30006`) and 0 payload bytes allocated even if truncated after the header.

## Key Functions

- `new_reader(data []u8, endian Endianness, limits Limits) !Reader`
- `(r &Reader) position() int`, `remaining() int`, `is_eof() bool`
- `(mut r Reader) seek(pos int) !`, `(mut r Reader) skip(n int) !` (reject negative `pos`/`n` and out-of-range offsets atomically with `err_out_of_bounds`)
- `(mut r Reader) read_u8() !u8`, `read_u16() !u16`, `read_u32() !u32`, `read_u64() !u64`, `read_i16() !i16`, `read_i32() !i32`, `read_i64() !i64`, `read_f32() !f32`, `read_f64() !f64`
- `(mut r Reader) read_u16_le/be`, `read_u32_le/be`, `read_u64_le/be`
- `(mut r Reader) read_uvarint() !u64`, `read_svarint() !i64` (canonical unsigned LEB128 & ZigZag `min_i64 <-> max_u64`; on byte 10: `0x01` valid, redundant `0x00` -> `err_non_canonical_varint` `30008`, `0x02..0x7f` or continuation `>= 0x80` -> `err_varint_overflow` `30007`)
- `(mut r Reader) read_bytes_view(n int) ![]u8` (rejects `n < 0`), `read_length_prefixed_view() ![]u8`, `read_utf8_view(n int) !string` (accepts embedded NUL as valid UTF-8; rejects invalid UTF-8 without advancing cursor)
- `new_writer_into(mut dst []u8, endian Endianness, limits Limits) !Writer`
- `new_writer(capacity int, endian Endianness, limits Limits) !OwnedWriter` (rejects `capacity < 0` or `u64(capacity) > limits.max_frame_bytes`)
- `(mut w Writer) write_u8..write_f64`, `write_u16_le/be..write_u64_le/be`, `write_uvarint(v u64) !`, `write_svarint(v i64) !`, `write_bytes(src []u8) !` (rejects overlapping `src`/`dst` via `memory.ranges_overlap` before writing), `write_length_prefixed(src []u8) !`, `write_utf8(s string) !`, `bytes_view() []u8`, `written_len() int`, `remaining() int`
- `encode_uvarint_into(v u64, mut dst []u8) !int`, `decode_uvarint(src []u8) !(u64, int)`, `decode_u64_batch_into(src []u8, mut dst []u64) !(int, int)`, `decode_u32_batch_into(src []u8, mut dst []u32) !(int, int)`, `encode_svarint_into(v i64, mut dst []u8) !int`, `decode_svarint(src []u8) !(i64, int)` — batch decoders use zero-heap SWAR pre-validation and fast-path unpacking (`8x1B`, `4x2B`, branchless `9/10B`), reject overlapping `src`/`dst` with `err_invalid_policy`, stop cleanly at `dst.len` or clean EOF of `src`, enforce canonical/overflow parity (byte-10 for `u64`, byte-5 `1..0x0f` for `u32`), and leave `dst` strictly untouched on any error.
- `encode_frame_into(mut dst []u8, payload []u8, checksum ChecksumPolicy, limits Limits) !int` (rejects overlapping `payload`/`dst` before writing)
- `decode_frame(src []u8, checksum ChecksumPolicy, limits Limits) !(FrameView, int)`
- `read_next_frame(mut r Reader, checksum ChecksumPolicy) !(FrameView, bool)` (`false` on clean EOF at frame boundary; error on partial/corrupt frame with cursor unchanged)
- **Generic streaming adapters (non-atomic on transport I/O; zero interface boxing under `-gc none`):**
  - `write_frame_to[W](mut w W, payload []u8, checksum ChecksumPolicy, limits Limits) !int` (loops on short writes; rejects `n <= 0` without error as `err_unexpected_eof`; cannot retract already-written transport bytes on mid-stream error)
  - `read_frame_from[R](mut r R, checksum ChecksumPolicy, limits Limits) !(OwnedFrame, bool)` (loops on short reads; `io.Eof` before byte 0 returns `(OwnedFrame{}, false)` after safely freeing the boxed `io.Eof`; `io.Eof` or `n == 0` mid-header/payload/trailer returns `err_unexpected_eof` `30004`; checks `payload_len <= limits.max_frame_bytes` before allocating payload; cannot unread consumed transport bytes)

## Invariants & V 0.5.3 `-gc none` Note

- Never performs raw struct pointer casting; all multi-byte loads/stores use explicit byte-wise little/big-endian assembly.
- Clean EOF at a frame boundary (`false`) is strictly distinguished from mid-field truncation (`err_unexpected_eof`), bad framing/policy mismatch (`err_invalid_frame`), checksum corruption (`err_corrupt_checksum`), and cap breaches (`err_limit_exceeded`).
- Every failed in-memory read or write (`Reader`, `Writer`, `OwnedWriter`, `encode_frame_into`) leaves cursor position and destination bytes unchanged.
- **V 0.5.3 `-gc none` narrow-scalar note (`vlang/v#33658`):** Isolate unwraps of `!u8`, `!u16`, `!u32`, `!i16`, `!i32`, and `!bool` into helper functions separate from stack-allocated owning structs with `defer destroy()` to avoid compiler `call_provenance_borrow` heap promotion leaks.
