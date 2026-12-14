# Mathematical Laws and Compliance Suites

Every module in `radoxv/codec` pairs unit/negative/boundary tests (`*_test.v`)
with deterministic law and differential oracle suites (`*_laws_test.v`) using
pinned PRNG seeds (SplitMix64) and independent reference checks. Laws are
designed for execution under both V default GC and `-gc none` +
ASan/LSan/UBSan (`make lsan`).

---

## 1. Binary Core (`codec`)

- **Endian Round-Trip Law:** For any seeded value `x` of `u16`/`u32`/`u64`/`i16`/`i32`/`i64`/`f32`/`f64` and explicit `endian in {.little, .big}`, `read(write(x, endian), endian) == x`, and byte order matches an independent bit-shift oracle.
- **Canonical LEB128 & ZigZag Bijection Law:** For every `u64` (including `0`, `127`, `128`, `max_u32`, `max_u64`) and `i64` (including `0`, `-1`, `1`, `min_i64`, `max_i64`), `decode_uvarint(encode_uvarint_into(u)) == u` and `decode_svarint(encode_svarint_into(s)) == s`. Every encoded varint is minimal length (`<= 10` bytes); every non-canonical overlong encoding and 10th-byte/11-byte overflow is rejected with `err_non_canonical_varint` / `err_varint_overflow`.
- **Frame Integrity & Corruption Law:** For any payload within `Limits.max_frame_bytes`, `decode_frame(encode_frame_into(p, .crc32c)) == p`. Flipping any single bit in the header, payload, or trailer is rejected (never silently accepted); truncating by `1..frame.len` bytes returns `err_unexpected_eof`.
- **In-Memory Error Atomicity Law:** For any sequence of valid and intentionally invalid in-memory reads/writes, a failed `read_*` leaves `Reader.position()` unchanged and a failed `write_*` leaves `Writer.written_len()` and destination bytes unchanged.

## 2. Schema Descriptors (`codec.schema`)

- **Order-Independent Fingerprint Law:** Permuting the order of `FieldSpec` entries in `new_schema` leaves `fingerprint()` bit-for-bit identical (verified against an independent FIPS 180-4 SHA-256 reference vector and seeded random permutations).
- **ID Uniqueness & Name Invariance Law:** Duplicate field IDs, `id == 0`, duplicate names, or invalid UTF-8 names always fail closed.
- **Compatibility Directionality & Reflexivity Laws:**
  - Reflexivity: any valid `Schema` is `.backward`, `.forward`, and `.full` compatible with itself.
  - Duality: `B.compatible(A, .backward).is_compatible == A.compatible(B, .forward).is_compatible` under symmetric exact-type policy.
  - Full Equivalence: `B.compatible(A, .full).is_compatible == (B.compatible(A, .backward).is_compatible && B.compatible(A, .forward).is_compatible)`.

## 3. Strict RFC 8259 JSON (`codec.json`)

- **Encode-Decode Round-Trip Law:** For arbitrary generated valid JSON values (nested objects, arrays, escaped Unicode strings including supplementary planes `U+10000..U+10FFFF`, integers, finite floats, booleans, null) within `JsonLimits`, `parse(encode(v))` yields semantically equivalent values.
- **Canonical Determinism Law:** Encoding any `JsonView` with `encode_canonical_from_view_into` produces identical bytes regardless of original object key permutation, and re-canonicalizing is idempotent: `canon(canon(x)) == canon(x)`.
- **Strict RFC 8259 Rejection Law:** UTF-8 BOM, invalid UTF-8, lone UTF-16 surrogates (`\uD800`, `\uDC00`), unescaped control bytes (`0x00..0x1F`), leading zeros (`01`), trailing commas, comments, trailing garbage, non-finite floats (`NaN`/`Inf`), and depth/byte/token cap breaches are unconditionally rejected.
- **Duplicate Key Policy Law:** Objects with duplicate keys fail under `.reject` and deterministically observe the final value under `.last_wins`.

## 4. Schema-Driven Wire Codecs (`codec.schema_codec`)

- **Wire Round-Trip Law (Protobuf & CBOR):** For any valid `Record` conforming to `Schema` and `format in {.protobuf_wire, .cbor_rfc8949}`, `decode_record(encode_record(rec)) == rec`.
- **Canonical Encoding Law:** Under `DeterminismPolicy.canonical`, permuting insertion order of fields in a `Record` produces byte-for-byte identical output in both Protobuf wire (ascending field ID) and CBOR RFC 8949 Section 4.2 (shortest integer form, definite lengths, ascending integer keys).
- **Unknown-Field Policy Law:** Given bytes containing extra valid wire fields absent from `Schema`: `.reject` fails with `err_unknown_field`, `.ignore` succeeds and discards them, and `.preserve` retains the exact raw unknown field payloads across round-trip inspection.
- **Migration Conservation & Lossy Honesty Law:** When `dst` preserves all fields of `src`, `plan_migration(src, dst, .forbid_lossy)` succeeds (`is_lossy() == false`) and preserves all field values. Dropping any field fails under `.forbid_lossy` and succeeds with `is_lossy() == true` and exact `dropped_field_ids()` under `.allow_lossy`.

## 5. Pinned Unicode Text (`codec.text`)

- **UTF-8 Boundary Conservation Law:** For any valid `TextView`, concatenating all `CodepointSpan` slices or all `Grapheme` slices reconstructs the exact original byte sequence with zero gaps and zero overlaps (`sum(g.byte_len) == tv.byte_len()`).
- **Mid-Codepoint Rejection Law:** For any multi-byte UTF-8 character starting at offset `i` with length `k > 1`, `slice_bytes(i + j, ...)` for `1 <= j < k` always fails with `err_not_char_boundary`.
- **UAX #15 Normalization Idempotence & Fast-Path Parity Law:** For all four forms `f in {.nfc, .nfd, .nfkc, .nfkd}`, both pinned profiles `p in {.u16_0, .u18_0}`, and any valid input (including algorithmic Hangul syllables `U+AC00..U+D7A3`, combining mark reorderings, precomposed/decomposed sequences, and tight `TextLimits`), `normalize_with_profile(normalize_with_profile(x, f, p), f, p) == normalize_with_profile(x, f, p)`, canonically equivalent inputs map to identical `.nfc` and `.nfd` byte sequences, and the ASCII / `Quick_Check == Yes` fast paths match the full unoptimized pipeline bit-for-bit on both output bytes and error codes.
- **Override Table Well-Formedness & Profile Isolation Law:** Every U18 override table is strictly sorted and non-overlapping with explicit negative entries for removals/reclassifications; `.u16_0` tables and default APIs (`normalize`, `normalize_into`, `graphemes()`, `unicode_version`) remain frozen bit-for-bit; `table_hash()` matches live SHA-256 over all effective const tables for each profile.
- **Locale Order & Confusable Non-Equivalence Law:** For any valid `Locale` and `CollationMode`, `compare` is reflexive (`compare(a, a) == 0`), antisymmetric (`compare(a, b) == -compare(b, a)`), and transitive. Distinct scripts with visually similar glyphs (e.g., Latin `'a'` `U+0061` vs Cyrillic `'а'` `U+0430`) never compare equal (`compare != 0`).

## 6. Bounded Compression (`codec.compress`)

- **Lossless Round-Trip Law:** For every `algo in {.deflate, .zlib, .gzip, .lz4_frame, .snappy_frame}`, `level in {.store, .fast, .balanced}`, and seeded payloads (empty, 1-byte, highly repetitive runs, pseudo-random incompressible data, multi-block >64 KiB streams), `decode(encode(x, algo, level), algo) == x`.
- **Streaming Equivalence Law:** Feeding compressed bytes to `Decoder` in arbitrary chunk sizes (`1`, `3`, `7`, `64`, `4096` bytes) yields byte-for-byte identical decompressed output to one-shot `decode`.
- **Standard Interoperability Law:** Golden RFC 1950 (`zlib`), RFC 1951 (`deflate`), RFC 1952 (`gzip`), LZ4 Frame v1.6.1, and Snappy Framing payloads generated independently verify exact decoding and checksum validation (Adler-32, IEEE CRC-32, xxHash32, masked Castagnoli CRC32C).
- **Anti-Decompression-Bomb Law:** High-ratio payloads exceeding `Limits.max_output_bytes` or `Limits.max_expansion_ratio` abort incrementally before allocating or emitting beyond the ceiling.
- **Dictionary ID Law:** LZ4 Frame streams encoded with `dict_a` decode identically with `dict_a` and fail closed with `err_dictionary_mismatch` when decoded with `dict_b` or without a dictionary.

## 7. C ABI Interop (`codec.interop`)

- **ABI Compatibility Law:** `AbiVersion.compatible` is reflexive, requires identical `major` and `layout_hash`, and enforces directional minor compatibility (`provider.minor >= consumer.minor`).
- **C Layout Alignment Law:** For every scalar `Schema`, `c_abi_layout(s)` produces offsets divisible by each field's C alignment, non-overlapping field byte ranges `[offset, offset + size)`, and total `size_bytes()` divisible by `alignment()`, verified against compiled C `sizeof`/`_Alignof`/`offsetof`.
- **Foreign Allocator Once-Only Law:** Calling `ForeignBuffer.close()` `N >= 1` times invokes `ForeignFreeFn` **exactly once** with the exact original `(ptr, len, ctx)` tuple, failed `adopt_foreign_buffer` invokes `ForeignFreeFn` **zero times**, and every post-close read fails closed.
- **Zero-Unwind Status Law:** Every `codec` / `interop` error code maps deterministically through `status_from_error` to a non-zero negative `AbiStatus`, and `status == 0` maps strictly to success.
