# Changelog

User-visible changes, newest release first.

## [Unreleased]

## 0.3.3

- **`codec.compress`:** speed up validated LZ4, Snappy, and DEFLATE back-references with bulk match copies; preserve dictionary, size, and memory-budget checks.
- **Testing:** require 62% line coverage per instrumented library source file in Linux CI and add boundary tests for match copying, schema migration, JSON schema validation, and native-library loading.

## 0.3.2

- Adopt the 96-rule `gc-none-v053` profile, pin DRIFT `0.19.0`, and use shared
  CI and release workflows `v1.0.11`.
- **`codec.json`:** add value-receiver `JsonDocument.root_view() !JsonView` alongside `(&JsonDocument).root()` to avoid taking `&doc` at the call site and prevent V 0.5.3 `memdup` leaks when returning `helper(v)` with `defer { doc.destroy() }` under `-gc none`; add unit and LSan regression test; document `Encoder.write_f64` round-trip guarantees and pinned `vlib/strconv.f64_to_str_l` fixed-point expansion limits in `json/encoder.v` and `docs/modules/json.md`.
- **Tooling (`vlint.toml`):** enable `vlint 0.3.6` rules `mem-spawn-stack-addr-leak = "error"` (`vlang/v#35004`) and `mem-uninit-voidptr-hazard = "warn"` (76/76 rules).

## 0.3.1
- **`codec.interop`:** replace non-ISO object-to-function pointer casts in `interop/codec_abi.h` (`codec_abi_invoke_probe` and Windows `codec_abi_dl_sym`) with `sizeof`-guarded `memcpy` so strict `-std=c11 -Wpedantic` builds emit zero warnings; replace overlapping-unsafe `vmemcpy` with `vmemmove` in `to_c_nul_terminated_into` and `ForeignBuffer.copy_into`; validate `new_call_frame` capacity against `max_i32` on 64-bit `int` builds and enforce full `AbiArg` scalar/bytes layout invariants in `CallFrame.push` (`err_invalid_policy`) and `CallFrame.call` (`err_foreign_call_failed`).
- **`codec.compress`:** enforce LZ4 Frame v1.6.1 `BD` `Block MaxSize` on decompressed literal and match output (`compress/lz4.v`); reject decoding from empty Huffman tables immediately with `err_corrupt_stream` without advancing `BitReader` (`compress/deflate.v`); compact drained output prefixes in streaming Snappy `Decoder.feed_snappy` and move final decoded buffers directly in `Decoder.finish` to keep peak memory bounded (`compress/compress.v`).
- **`codec.schema_codec`:** reject non-well-formed 1-byte CBOR simple values `< 32` (`0xf8 0x00..0x1f`) with `err_corrupt_wire` in both `.standard` and `.canonical` modes per RFC 8949 §3.3 (aligning `0xf8 0x00..0x17` in `.canonical` from `err_non_canonical` to well-formedness error `err_corrupt_wire`), bound indefinite-length CBOR byte/text string chunks against `Limits.max_elements`, and enforce `Limits.max_elements` cumulatively across preserved unknown CBOR fields on both decode and encode (`schema_codec/cbor.v`).

## 0.3.0

- **`codec` (root):** add zero-heap, error-atomic SWAR batch varint decoders `decode_u64_batch_into` and `decode_u32_batch_into` with 8-way 1-byte, 4-way 2-byte, and branchless 9/10-byte fast paths, overlap rejection (`err_invalid_policy`), strict byte-10/byte-5 canonical/overflow parity, and an accelerated single-value `decode_uvarint` fast path.
- **`codec.json`:** replace `vlib/strconv.atof64` in `JsonView.as_f64` with a zero-heap Clinger + 128-bit Eisel–Lemire binary64 parser and exact base-10/base-2 rounding fallback (`json/f64_parse.v`), fixing 18-digit truncation on halfway ties and subnormals while preserving bit-exact IEEE-754 round-to-nearest-ties-to-even; accelerate `Tokenizer` with adaptive 8-byte SWAR string/whitespace scanning and convert `parse()` to a single-pass structural tape builder with zero-allocation inline small-object duplicate checks (`<= 8` members) and pure read-only borrowed views (0 TSan races).
- **`codec.compress`:** optimize RFC 1951 DEFLATE/zlib/gzip encoding (`compress/deflate.v`) with a bounded 32 KiB circular `prev` window (scaled down for small inputs, capped at 384 KiB constant pointer-width working memory on 64-bit instead of unbounded `4 * input.len`), precomputed `const` fixed-Huffman literal/length/distance tables, 8-byte SWAR match comparison, lazy matching and multi-block stored fallback for `.balanced`, and read-only borrowed views in `deflate_stored` (0 TSan races on shared inputs).
- **`codec.text`:** accelerate UAX #29 extended grapheme cluster segmentation (`text/grapheme.v`, `text/grapheme_dfa.v`) for both `.u16_0` and `.u18_0` with a zero-lookup ASCII fast path, a shared 2-level paged property table (`~26.7 KiB` `const` ROM, 0 heap), and flat 32-stride DFA tables while keeping all frozen UCD base/override tables and `table_hash()` digests unchanged.
- **Contracts & docs:** add batch varint contract cases to `.drift/contracts/codec-core.toml` and bit-exact IEEE-754 `as_f64` halfway/subnormal case to `.drift/contracts/codec-json.toml`, bind `json/f64_parse.v` and `text/grapheme_dfa.v` (`7 contracts / 78 cases` total).

## 0.2.0

- **`codec.text`:** add explicit `UnicodeProfile` (`.unset`, `.u16_0`, `.u18_0`) with canonical FIPS 180-4 SHA-256 `table_hash()` / `table_hash_hex()`, profile-aware `normalize_with_profile` / `normalize_into_with_profile` / `TextView.graphemes_with_profile`, and UCD property queries `combining_class(cp)` and `is_combining_mark(cp)`. Unicode 18.0.0 support uses compact sorted non-overlapping override tables (`text/unicode_u18_overrides.v`) with explicit negative entries for removals/reclassifications (`Prepend`, `Extended_Pictographic`, `InCB=Extend`), a profile-specific U18 compatibility decomposition pool, and the updated UAX #29 18.0.0 GB9c rule, while freezing `.u16_0` and legacy `normalize` / `normalize_into` / `graphemes()` / `unicode_version` bit-for-bit.
- **`codec.text`:** add zero-allocation pure-ASCII (`kernels.bytes.is_ascii`) and UAX #15 `Quick_Check == Yes` (`text/unicode_quick_check.v`, monotonic CCC + conservative decomposed combining-run and output-byte limit guards, never bypassing `Maybe` or `No`) fast paths for both `.u16_0` and `.u18_0`, differentially verified against the full normalization pipeline and the complete official Unicode 16.0.0 (`19,965` vectors + `1,094,979` unlisted CPs; `1,093/1,093` `GraphemeBreakTest.txt`) and Unicode 18.0.0 (`20,171` vectors + `1,094,910` unlisted CPs; `853/853` `GraphemeBreakTest.txt`) conformance suites.
- **Tooling, CI & release:** add `text/text_test.v` (concurrent multi-threaded profile reader suite) to `TSAN_TESTS` and `bridge-provenance` to `drift-gate` in `Makefile`; update `.github/workflows/ci.yml` `v_deps` to `radoxv/base@v0.2.4`, `radoxv/memory@v0.2.0`, and `radoxv/kernels@v0.3.0`; enable `attach_drift_evidence: true` in `.github/workflows/release.yml`; enable `vlint` 0.3.2 rules (`ffi-win-proto-conflict`, `mem-vlib-log-leak`) in `vlint.toml`; expand `.drift/contracts/codec-text.toml` to 15 cases (`7 contracts / 75 cases` total).

## 0.1.1 — 2026-12-11

- **`codec.compress`:** fix cumulative lifetime output and consumed-input accounting in streaming Snappy `Decoder` (`feed_snappy`/`snappy_decode_chunk`) so `max_output_bytes` and `max_expansion_ratio` are invariant to caller `read()` drain schedule.
- **`codec.interop`:** extend real compiled C shared-library oracle against `interop/codec_abi.h` to Windows (`windows-latest` CI) with non-ASCII UTF-8 path loading (`LoadLibraryW`/`MultiByteToWideChar`), `GetProcAddress`, `FreeLibrary`, and C `sizeof`/`_Alignof`/`offsetof` verification.
- **`codec.text`:** verify `codec.text.normalize` against the complete official Unicode 16.0.0 `NormalizationTest.txt` (`19,965` lines + `1,094,979` unlisted codepoints = `4,779,216` assertions, `0` failures) and add curated UCD 16.0.0 regression vectors to `text/text_test.v`.
- **`codec`:** add frozen `radoxv/storage` `v0.1.0` binary compatibility regression test (page header, journal records, clean EOF, torn tail, corrupt interior record).
- **Tooling & dependencies:** align CI and docs to `radoxv/base@v0.2.2`, `radoxv/kernels@v0.2.0`, and `vlint` `0.3.1` semantic policy v2 (`66/66` rules active); simplify consumed-error cleanup to `errors.destroy_error(err)`.
- **Docs:** clarify `JsonView.get` complexity (`O(members)` with `O(1)` subtree skipping per sibling).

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
