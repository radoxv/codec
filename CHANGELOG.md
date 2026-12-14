# Changelog

User-visible changes, newest release first.

## [Unreleased]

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
