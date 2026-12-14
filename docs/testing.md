# Verification and Testing Strategy

`radoxv/codec` combines native unit/negative/boundary tests, pinned-seed
mathematical law tests, standard wire-format interoperability vectors,
`-gc none` sanitizer sweeps, concurrent read-only TSan checks, static policy
linting, external consumer probes, and DRIFT contract verification.

## 1. Test Layout

Every module ships paired native suites:
- `<mod>_test.v` — unit, boundary, malformed-input, anti-DoS cap, negative
  policy (`.unset` / zero value), and RFC/spec golden vector tests.
- `<mod>_laws_test.v` — deterministic property, round-trip, canonicality,
  differential oracle, and error-atomicity tests with pinned SplitMix64 seeds
  (any discovered counterexample is retained as a permanent regression case).
- `examples/basic/main.v` — end-to-end runnable public API example compiled
  and executed under both GC default (`make test`) and `-gc none` + ASan/LSan
  (`make lsan`).
- `tools/drift/tests/codec_*_drift_test.v` — DRIFT bridge suites exercising
  the real public API via qualified `import codec.*` imports and verifying
  contract mutants.

## 2. Adversarial & Malformed-Input Coverage

Because `codec` parses untrusted external inputs, every parser and decoder is
tested explicitly against adversarial inputs:
- **Binary framing (`codec`):** 11-byte and non-canonical overlong varints,
  4 GiB header length claims (`err_limit_exceeded` with 0 payload allocation),
  single-bit flips in header/payload/CRC32C, truncated frames at every byte
  offset, non-zero reserved flags.
- **JSON (`codec.json`):** UTF-8 BOM, overlong UTF-8, lone high/low UTF-16
  surrogates (`\uD800`, `\uDC00`, reversed pair `\uDC00\uD800`), unescaped
  control bytes `0x00..0x1F`, deeply nested `[[[...]]]` beyond `max_depth`,
  leading zero numbers (`01`), `NaN`/`Infinity`, trailing commas, trailing
  tokens, duplicate keys under `.reject` and `.last_wins`.
- **Protobuf / CBOR (`codec.schema_codec`):** field ID `0`, deprecated group
  wire types `3`/`4`, truncated length-delimited payloads, CBOR indefinite
  lengths in `.canonical`, non-minimal CBOR integers (`0x18 0x05`), duplicate
  CBOR map keys, unknown fields under `.reject`/`.ignore`/`.preserve`.
- **Text (`codec.text`):** overlong/surrogate UTF-8, mid-codepoint byte slices,
  excessive combining-mark floods exceeding `max_combining_run`, malformed
  BCP 47 tags, cross-script confusables (`'a'` vs Cyrillic `'а'`).
- **Compression (`codec.compress`):** decompression bombs (highly repetitive
  compressed streams exceeding `max_output_bytes` or `max_expansion_ratio`),
  corrupted Adler-32 / IEEE CRC-32 / xxHash32 / masked CRC32C checksums,
  truncated streams, invalid Huffman tables / LZ4 match offsets past window,
  wrong `Dictionary` ID, and `base.resources.Budget` exhaustion.
- **Interop (`codec.interop`):** `nil` `ForeignFreeFn`, `ptr == nil` with
  non-zero `len`, unacknowledged `load_native_trusted`, missing shared library
  or symbol, interior NUL bytes in C strings, double `close()`, ABI major /
  layout-hash mismatch.

## 3. Local Verification Targets

Run `export V_C_ERROR_BUG_REPORT_DISABLED=1` and then:

| Target | What it verifies |
| --- | --- |
| `make check-imports` | Strictly acyclic 2-layer DAG; only `base`, `memory`, `kernels`, and audited `vlib`; no shadowed bare `json`/`compress`. |
| `make check-docs` | Version parity (`v.mod`, `codec.v`, `.v-version`, `vlint.toml`, `README.md`), Markdown links, module doc coverage, DRIFT counts, and `README.md` Quick Start compile check under `-W -gc none -check`. |
| `make ext-probe` | External consumer in `/tmp` importing all 7 `codec` modules alongside `vlib` under both GC default and `-gc none`. |
| `make fmt` / `make vet` | Exact `v fmt -verify` formatting and zero `v vet` diagnostics. |
| `make test` | All 14 native unit/law test suites + `examples/basic` under default GC. |
| `make lsan` | All 14 test suites + `examples/basic` compiled and executed directly under `-gc none` + GCC ASan/LSan/UBSan (`0 leaks`). |
| `make tsan` | Concurrent read-only suites (`schema`, `json`, `text`, `compress`) under `-gc none` + ThreadSanitizer (`0 races`). |
| `make lint` | Semantic `vlint.toml` v2 policy check (`gc_none = true`, `v_version = "0.5.3"`). |
| `make drift-check` / `make drift-gate` | DRIFT schema validation (`tools/drift/cli-version`), 7 contracts / 75 cases, and contract mutant verification. |
| `make bridge-provenance` | SHA-256 verification of vendored `tools/drift/bridges/drift_v`. |
| `make check` | Runs all targets above in sequence. |

Optional manual probe: `python3 tools/mutation_probe.py --run` applies curated
mutants for manual review (never a release gate or mutation score).
