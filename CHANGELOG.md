# Changelog

User-visible changes, newest release first.

## [Unreleased]

- Align CI and documentation dependency pin to `radoxv/base@v0.2.2`.
- Enable the 5 new `vlint` `0.3.1` rules in `vlint.toml` (`66/66` active, 0 disabled).

## 0.1.0 — 2026-12-11

Initial open-source release under the MIT License.

- **`codec` (root):** explicit `Endianness`, anti-DoS `Limits`, error-atomic in-memory binary `Reader`/`Writer`/`OwnedWriter`, canonical LEB128/ZigZag varints, Castagnoli CRC32C-verified binary framing (`FrameView`, `OwnedFrame`), and generic streaming `read_frame_from[R]`/`write_frame_to[W]`.
- **`codec.schema`:** authoritative `Schema` descriptors, compile-time `of[T]` reflection with `@[schema.FieldId: N]`, zero-allocation FIPS 180-4 SHA-256 order-independent `fingerprint()`, directional structural compatibility checking (`.backward`/`.forward`/`.full`), `SchemaDiff`, and `base.validate` reporting.
- **`codec.json`:** strict RFC 8259 incremental `Tokenizer`, zero-copy structural-index `JsonDocument`/`JsonView`, $O(N)$ decoded-key duplicate policies (`.reject`/`.last_wins`), UTF-8 BOM and lone/reversed-surrogate rejection, typed `decode[T]`, schema validation, and error-atomic canonical key-sorted `Encoder`.
- **`codec.schema_codec`:** V6 `codec.schema` adapter compiling canonical `codec.schema.Schema` into Protobuf binary wire and RFC 8949 §4.2 CBOR codecs with deterministic canonical output, nested map canonical validation, explicit unknown-field policies (`.reject`/`.ignore`/`.preserve`), and explicit lossy/non-lossy `Migration` with `ScalarDefault`.
- **`codec.text`:** pinned Unicode 16.0.0 `TextView` with char-boundary slicing, UAX #29 extended grapheme cluster iterator (`1093/1093` `GraphemeBreakTest.txt` 16.0.0), complete UCD 16.0.0 UAX #15 normalization (`.nfc`/`.nfd`/`.nfkc`/`.nfkd`) with combining-run caps, and explicit `Locale`-parameterized comparison preserving confusable non-equivalence.
- **`codec.compress`:** leak-free pure-V standard compression (RFC 1951 DEFLATE, RFC 1950 zlib, RFC 1952 gzip, LZ4 Frame v1.6.1 with verified prefix `Dictionary`, Snappy Framing with masked CRC32C), streaming `Decoder` with explicit `finish()`, anti-decompression-bomb `Limits`, and live `OwnedBytes` `base.resources.Budget` lease retention.
- **`codec.interop`:** normative C11 header (`interop/codec_abi.h`), `AbiVersion` negotiation, schema-derived `CAbiLayout`, matching-allocator `ForeignBuffer`, trust-acknowledged `ForeignHandle`, and zero-unwind `CodecAbiArg` `CallFrame`/`AbiStatus` marshalling.
- **Verification & Governance:** acyclic Phase-03 import check (`radoxv/base`, `radoxv/memory`, `radoxv/kernels` only), 0-leak `-gc none` ASan/LSan/UBSan (`make lsan`), 0-race ThreadSanitizer concurrent reader checks (`make tsan`), `vlint` `0.2.1` (`VL001`–`VL046`), external `VMODULES` probe, and 7 owner-approved DRIFT contracts (`7/7 green`, `70 verified`).
