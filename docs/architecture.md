# Architecture and Acyclic Import DAG — `radoxv/codec`

`radoxv/codec` sits in **Phase 03 (Core / Infrastructure)** of the V6
industrial ecosystem DAG. It provides authoritative schema descriptors,
bounded binary I/O and framing, strict RFC 8259 JSON, schema-driven wire
codecs (Protobuf wire and CBOR RFC 8949), pinned Unicode 15.1.0 text
processing, bounded streaming compression, and explicit C ABI interop.

## 1. Scope & Ecosystem Boundaries

- **Included (7 V6 Atlas surfaces):**
  1. `codec` (P1) → root module `import codec`
  2. `schema` (P1) → `import codec.schema`
  3. `codec.json` (P2) → `import codec.json`
  4. `codec.schema` (P2, adapter) → `import codec.schema_codec` *(compiles canonical `codec.schema.Schema`; never defines a second `Schema`)*
  5. `text` (P2) → `import codec.text`
  6. `compress` (P2) → `import codec.compress`
  7. `interop` (P1, adapter) → `import codec.interop`
- **Explicitly excluded:** `columnar` and `query` live in the separate
  `radoxv/query` repository. Network transports (`wire`), concurrency
  schedulers (`tasks`, `flow`), persistence (`storage`), and collections
  (`collections`) are out of scope and forbidden as imports.

## 2. Allowed Runtime Dependencies (Zero Cycles)

External runtime dependencies declared in `v.mod` and enforced by
`python3 tools/check_imports.py`:

- `radoxv/base` (`v0.2.0`): `base.errors`, `base.validate`, `base.resources`
- `radoxv/memory` (`v0.1.0`): `memory`, `memory.layout`
- `radoxv/kernels` (`v0.1.0`): `kernels.bits`, `kernels.bytes`
- Audited V `0.5.3` `vlib` only: `io`, `math`, `strconv` (plus normative C header `interop/codec_abi.h`; `vlib/dl` is intentionally NOT imported because of `-gc none` diagnostic/Windows `to_wide()` leaks)

Forbidden prefixes in production code: `collections`, `tasks`, `flow`,
`storage`, `query`, `wire`, `ai`, `check`, `drift_v`. Bare submodule imports
(`schema`, `json`, `schema_codec`, `text`, `compress`, `interop`) are also
rejected inside the repository by `tools/check_imports.py`.

## 3. Two-Layer Internal Module DAG

```
Layer 1 (Adapters & Formats)
  codec.json         ──► codec, codec.schema, base.errors, memory, kernels.bytes, math, strconv
  codec.schema_codec ──► codec, codec.schema, base.errors, memory, kernels.bits, kernels.bytes, math
  codec.compress     ──► codec, base.errors, base.resources, memory, kernels.bits, kernels.bytes
  codec.interop      ──► codec.schema, base.errors, memory, memory.layout  (+ interop/codec_abi.h)

Layer 0 (Core Primitives)
  codec              ──► base.errors, memory, kernels.bits, kernels.bytes, io, math
  codec.schema       ──► base.errors, base.validate, kernels.bytes
  codec.text         ──► base.errors, memory, kernels.bytes
```

Every internal import strictly descends from Layer 1 to Layer 0. No Layer 0
module imports any sibling or Layer 1 module.

## 4. Disjoint Local Error Code Ranges

To keep numeric error discrimination unambiguous across the V6 stack
(`base` `1000..8999`, `memory` `10000..10999`, `kernels` `20000..20999`),
`radoxv/codec` allocates `30000..30699` (100 codes per module), always paired
with canonical `base.errors.Code` categories via `errors.new_literal(...)`:

| Module | Range | Spec |
| --- | --- | --- |
| `codec` | `30000..30099` | [docs/modules/codec.md](modules/codec.md) |
| `codec.schema` | `30100..30199` | [docs/modules/schema.md](modules/schema.md) |
| `codec.json` | `30200..30299` | [docs/modules/json.md](modules/json.md) |
| `codec.schema_codec` | `30300..30399` | [docs/modules/schema_codec.md](modules/schema_codec.md) |
| `codec.text` | `30400..30499` | [docs/modules/text.md](modules/text.md) |
| `codec.compress` | `30500..30599` | [docs/modules/compress.md](modules/compress.md) |
| `codec.interop` | `30600..30699` | [docs/modules/interop.md](modules/interop.md) |

## 5. Key Engineering Decisions

1. **Single Authoritative `Schema`:** `codec.schema.Schema` is the sole schema
   type. `codec.json`, `codec.schema_codec`, and `codec.interop` accept
   `&schema.Schema` rather than creating parallel descriptor graphs.
2. **Leak-Free Pure-V Cryptography & Compression:** Empirical ASan/LSan probes
   on V 0.5.3 `-gc none` demonstrated internal heap leaks in
   `vlib/crypto.sha256` and `vlib/compress/{deflate,zlib,gzip,snappy,lz,zstd}`.
   Accordingly, `codec.schema` implements a zero-allocation FIPS 180-4 SHA-256
   for `fingerprint()`, and `codec.compress` implements standard RFC 1951
   DEFLATE, RFC 1950 zlib, RFC 1952 gzip, LZ4 Frame v1.6.1, and Snappy Framing
   in pure leak-free V with zero custom formats and zero external C libraries.
3. **Explicit Anti-DoS Bounds Everywhere:** Untrusted wire headers, JSON
   nesting, Unicode combining runs, and compressed streams are capped via
   explicit `Limits` structs before allocating buffers or expanding payloads.
4. **Honest FFI Boundary:** `codec.interop.load_native_trusted` enforces an
   explicit non-isolation acknowledgement and matching foreign allocator
   callbacks (`ForeignFreeFn`), never claiming sandbox isolation or passing
   unstable V runtime layouts across C ABI.
