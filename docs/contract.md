# Behaviour Contracts and DRIFT Assurance

DRIFT schema `0.3` is the sole authoritative source for approved behavioural
contracts (pinned CLI version in `tools/drift/cli-version` and source revision
in `tools/drift/revision`). `README.md` and `docs/modules/*.md` document the
API; they never override approved contracts.

## Contract Plan (7 Modules, 78 Cases)

All 7 contracts use the typed `codec-api@1` profile
(`.drift/profiles/codec-api@1.toml`), where:
- `when.operation`, `when.text_arg`, `when.text_secondary`, `when.int_input`,
  `when.int_arg`, `when.int_limit`, `when.float_input`, `when.samples`,
  `when.samples_b`, `when.flag` define the deterministic scenario;
- `then.ok`, `then.int_output`, `then.int_secondary`, `then.bool_output`,
  `then.bool_secondary`, `then.text_output`, `then.items` express the expected
  observable outcome;
- `then.error_code` records the stable decimal error code (`30000..30699`, or
  `""` on success) and `then.category` records the canonical `base.errors.Code`
  category name — never fragile diagnostic prose.

| Contract file | Module | Code binding | Core verified properties |
| --- | --- | --- | --- |
| `.drift/contracts/codec-core.toml` | `codec` | `codec.v`, `reader.v`, `writer.v`, `varint.v`, `frame.v`, `codec_test.v`, `codec_laws_test.v` | Explicit LE/BE round-trip, canonical LEB128/ZigZag & overlong/overflow rejection, CRC32C frame integrity & single-bit tamper rejection, clean EOF vs truncated frame, pre-alloc frame limit cap, error atomicity on failed read/write, `.unset`/zero-value fail-closed |
| `.drift/contracts/codec-schema.toml` | `codec.schema` | `schema/**` | Golden FIPS 180-4 SHA-256 `fingerprint()` & permutation invariance, compile-time `of[T]` with `@[schema.FieldId: N]`, duplicate/zero ID rejection, `.backward`/`.forward`/`.full` directional compatibility & widening asymmetry, `SchemaDiff`, `validate_schema_report` |
| `.drift/contracts/codec-json.toml` | `codec.json` | `json/**` | Exact 9-token sequence & EOF, UTF-8 BOM & invalid UTF-8 rejection, lone high/low & reversed surrogate rejection, strict RFC 8259 numbers/1e309/trailing-garbage rejection, exact depth `N`/`N+1` cap, decoded-key duplicate `.reject` vs `.last_wins` (`{"\u0061":1,"a":2}`), `JsonView` lookup, `decode[T]` & `validate_against_schema`, canonical key-sorted encoding |
| `.drift/contracts/codec-schema-codec.toml` | `codec.schema_codec` | `schema_codec/**` | Golden Protobuf wire (`08990112026869`) & RFC 8949 §4.2 CBOR (`a301384c0262686903f93e00`) encode/decode, canonical order-independent determinism, CBOR indefinite/non-minimal rejection, unknown-field `.reject`/`.ignore`/`.preserve` + re-encode, missing required rejection, `Migration` `.forbid_lossy` vs `.allow_lossy` with `ScalarDefault` |
| `.drift/contracts/codec-text.toml` | `codec.text` | `text/text.v`, `text/utf8.v`, `text/grapheme.v`, `text/grapheme_dfa.v`, `text/normalize.v`, `text/locale.v`, `text/profiles.v`, `text/unicode_tables.v`, `text/unicode_u18_overrides.v`, `text/unicode_quick_check.v`, `text/text_test.v`, `text/text_laws_test.v` | Pinned `UnicodeProfile` (`.u16_0` frozen default + `.u18_0` sorted negative-entry overrides & SHA-256 `table_hash`), strict UTF-8 `TextView`, out-of-bounds vs mid-codepoint `slice_bytes` rejection, UAX #29 GB1–GB13 (CRLF, Hangul, ZWJ emoji, flags, U16/U18 GB9c Indic) exact offsets, UAX #15 `.nfc`/`.nfd`/`.nfkc`/`.nfkd` golden bytes, idempotence, ASCII/`Quick_Check` fast-path parity, combining-run cap, Turkic vs ASCII `Locale` comparison & confusable non-equivalence |
| `.drift/contracts/codec-compress.toml` | `codec.compress` | `compress/**` | Independent RFC 1950 `zlib` & RFC 1952 `gzip` golden decoding + round-trips across all 5 standard formats, streaming chunked `Decoder` with `finish()` & truncation detection, corrupted checksum rejection, incremental anti-zip-bomb output & ratio caps, live `OwnedBytes` `base.resources.Budget` lease retention across concurrent results, LZ4 `Dictionary` round-trip & `DictID` mismatch |
| `.drift/contracts/codec-interop.toml` | `codec.interop` | `interop/**` | Normative C header (`interop/codec_abi.h`), `AbiVersion` directional minor compatibility & high-bit `layout_hash` mismatch rejection, golden LP64/LLP64 `CAbiLayout` (`0x5aff2e12674f079a`) & V-managed string rejection, `ForeignBuffer` once-only `free_fn` & nil rejection, `load_native_trusted` non-isolation ack & missing lib/symbol handling, interior-NUL rejection, zero-unwind C `CodecAbiArg` `CallFrame`/`AbiStatus` round-trip |

## Governance Rules

- **Owner-only approval:** `.drift/config.toml` and all 7 contracts in
  `.drift/contracts/codec-*.toml` are owner-approved and verified locally via
  `make drift-check` and `make drift-gate` (`7/7 green, 7/7 current, 78 verified`).
  Agents never run `drift approve` on the owner's behalf, never forge
  `tools/drift/cli.sha256`, and never emit fabricated observations or receipts.
- **No production dependency on DRIFT:** `tools/check_imports.py` rejects any
  `drift_v` import outside `tools/drift/tests/`.
- `verified` proves only the declared predicates under the pinned bridge
  protocol; `killed` measures contract-mutant sensitivity, not an
  implementation-wide mutation score. See [docs/governance.md](governance.md)
  and [docs/evidence.md](evidence.md).
