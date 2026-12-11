# codec

[![CI](https://github.com/radoxv/codec/actions/workflows/ci.yml/badge.svg)](https://github.com/radoxv/codec/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![V 0.5.3](https://img.shields.io/badge/V-0.5.3-5d87bf.svg)
[![7 modules](https://img.shields.io/badge/modules-7-2ea44f.svg)](#modules)
[![GitHub Sponsors](https://img.shields.io/badge/Sponsor-rad--ox-ea4aaa?logo=githubsponsors)](https://github.com/sponsors/rad-ox)

Explicit-policy schema, bounded binary framing, strict JSON, Protobuf/CBOR
schema codecs, pinned Unicode text, bounded streaming compression, and C ABI
interop for **V**.

- **Bounded & fail-closed by design** — explicit `Limits`, `.unset` policy
  enums, canonical varints, strict RFC 8259 JSON (rejecting BOM, lone
  surrogates, and non-finite floats), incremental anti-decompression-bomb
  guards, and error-atomic cursors.
- **Dual memory mode (GC default & `-gc none`)** — verified **0 leaks** under
  GCC ASan/LSan/UBSan (`make lsan`) and **0 data races** under ThreadSanitizer
  (`make tsan`).
- **Acyclic Phase-03 DAG** — depends exclusively on
  [`radoxv/base`](https://github.com/radoxv/base) (`v0.2.0`),
  [`radoxv/memory`](https://github.com/radoxv/memory) (`v0.1.0`), and
  [`radoxv/kernels`](https://github.com/radoxv/kernels) (`v0.1.0`), enforced by
  `python3 tools/check_imports.py`.

## Installation

Add `radoxv/codec` and its three runtime dependencies to your `v.mod`:

```v
Module {
	name: 'my_app'
	version: '0.1.0'
	dependencies: [
		'https://github.com/radoxv/codec',
		'https://github.com/radoxv/kernels',
		'https://github.com/radoxv/memory',
		'https://github.com/radoxv/base',
	]
}
```

Or install directly into `VMODULES`:

```sh
v install https://github.com/radoxv/base
v install https://github.com/radoxv/memory
v install https://github.com/radoxv/kernels
v install https://github.com/radoxv/codec
```

## Quick Start

Frame a binary payload with Castagnoli CRC32C, fingerprint an authoritative
schema, parse strict JSON via a zero-copy structural view, and round-trip a
bounded LZ4 Frame payload under `-gc none`.

```v
module main

import base.errors
import codec
import codec.compress as ccomp
import codec.json as cjson
import codec.schema
import kernels.bytes as kbytes

fn run() ! {
	lim := codec.Limits{
		max_frame_bytes:   4096
		max_nesting_depth: 16
		max_elements:      64
		max_string_bytes:  1024
	}

	mut wire := []u8{len: 64}
	defer {
		unsafe { wire.free() }
	}
	payload := [u8(`o`), `k`, `!`]
	defer {
		unsafe { payload.free() }
	}
	n := codec.encode_frame_into(mut wire, payload, .crc32c, lim)!
	frame, consumed := codec.decode_frame(wire[..n], .crc32c, lim)!
	assert consumed == n && frame.checksum_verified && frame.payload.len == 3

	fields := [
		schema.FieldSpec{
			id:          1
			name:        'sensor_id'
			kind:        .u64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'reading'
			kind:        .f64_t
			requirement: .required
		},
	]
	defer {
		unsafe { fields.free() }
	}
	mut s := schema.new_schema('Reading', schema.SchemaVersion{ major: 1 }, fields, schema.SchemaLimits{
		max_fields:     32
		max_name_bytes: 64
	})!
	defer {
		s.destroy()
	}
	_ = s.fingerprint()!

	jlim := cjson.JsonLimits{
		max_bytes:        4096
		max_depth:        16
		max_tokens:       128
		max_string_bytes: 256
		max_members:      64
	}
	raw_json := '{"sensor_id":42,"reading":19.5}'.bytes()
	defer {
		unsafe { raw_json.free() }
	}
	mut doc := cjson.parse(raw_json, jlim, .reject)!
	defer {
		doc.destroy()
	}
	root := doc.root()!
	sid := root.get('sensor_id') or { return error('missing sensor_id') }
	assert sid.as_i64()! == 42

	clim := ccomp.Limits{
		max_input_bytes:       4096
		max_output_bytes:      4096
		max_expansion_ratio:   100
		min_ratio_check_bytes: 64
		max_memory_bytes:      65536
		max_dictionary_bytes:  4096
	}
	mut compressed := ccomp.encode(raw_json, .lz4_frame, .fast, clim)!
	defer {
		compressed.destroy()
	}
	mut restored := ccomp.decode(compressed.bytes(), .lz4_frame, clim)!
	defer {
		restored.destroy()
	}
	assert kbytes.equal_bytes(restored.bytes(), raw_json)
}

fn main() {
	run() or {
		errors.destroy_error(err)
		eprintln('codec quick start failed')
		exit(1)
	}
}
```

See the [runnable example](examples/basic/main.v) for a full 7-module
walkthrough covering binary framing, schema evolution, strict JSON, Protobuf
and CBOR codecs, Unicode grapheme/normalization, LZ4 dictionary compression,
and C ABI interop.

## Modules

Root module `codec.v` (`import codec`) exposes `codec.version` and core binary
framing alongside six symmetric submodules covering the 7 V6 `codec` surfaces:

| Module | Import | Use it for |
| --- | --- | --- |
| [Codec](docs/modules/codec.md) | `import codec` | Bounded binary `Reader`/`Writer`, explicit `Endianness` & `Limits`, canonical LEB128/ZigZag varints, CRC32C-verified binary `Frame` |
| [Schema](docs/modules/schema.md) | `import codec.schema` | Authoritative `Schema`, compile-time `of[T]`, order-independent SHA-256 `fingerprint()`, directional compatibility & `SchemaDiff` |
| [JSON](docs/modules/json.md) | `import codec.json` *(alias `as cjson` alongside `x.json2`)* | Strict RFC 8259 incremental `Tokenizer`, zero-copy structural `JsonView`, decoded-key duplicate policies, schema validation, canonical `Encoder` |
| [Schema Codec](docs/modules/schema_codec.md) | `import codec.schema_codec` | V6 `codec.schema` adapter: compiles canonical `codec.schema.Schema` into Protobuf binary wire & RFC 8949 §4.2 CBOR codecs, unknown-field policies, explicit `Migration` |
| [Text](docs/modules/text.md) | `import codec.text` | Pinned Unicode 16.0.0 `TextView` with char-boundary slicing, UAX #29 `GraphemeIter` (GB1–GB13 incl. GB9c), full UCD 16.0.0 UAX #15 normalization, explicit `Locale` comparison |
| [Compress](docs/modules/compress.md) | `import codec.compress` *(alias `as ccomp` alongside vlib `compress`)* | Leak-free pure-V RFC 1951 DEFLATE, RFC 1950 zlib, RFC 1952 gzip, LZ4 Frame v1.6.1 (+ prefix `Dictionary`), Snappy Framing, streaming `Decoder` with `finish()`, anti-zip-bomb `Limits` & live `base.resources.Budget` leases |
| [Interop](docs/modules/interop.md) | `import codec.interop` | Normative C header (`interop/codec_abi.h`), `AbiVersion` negotiation, schema-derived `CAbiLayout`, matching-allocator `ForeignBuffer`, trust-acknowledged `ForeignHandle`, zero-unwind `CallFrame` marshalling |

`columnar` and `query` are intentionally out of scope and live in
`radoxv/query`.

## Documentation

- [Architecture and acyclic DAG](docs/architecture.md) · [API design standard](docs/api-design.md)
- [Ownership, lifetime (`-gc none`), and error atomicity](docs/ownership-lifetime.md) · [Mathematical laws](docs/laws.md)
- [DRIFT contracts](docs/contract.md) · [Testing strategy](docs/testing.md) · [Governance](docs/governance.md) · [Evidence](docs/evidence.md)
- [Release checklist](docs/release.md)

## Verification & Development

Verified baseline: **V 0.5.3** ([`.v-version`](.v-version),
[`tools/v-commit`](tools/v-commit)), **`vlint` 0.3.0 or newer** (semantic policy in
[`vlint.toml`](vlint.toml)), and
**DRIFT 0.14.1** ([`tools/drift/revision`](tools/drift/revision),
7 contracts / 70 cases). Install `radoxv/base` (`v0.2.0`), `radoxv/memory`
(`v0.1.0`), and `radoxv/kernels` (`v0.1.0`) in `~/.vmodules` or check them out
as siblings named `base`, `memory`, and `kernels`.

```sh
export V_C_ERROR_BUG_REPORT_DISABLED=1
make check   # full gate: imports, docs, ext-probe, fmt, vet, test, lsan, tsan, lint, drift, provenance
make package # reproducible source archive and SHA256SUMS in .build/dist
```

<details>
<summary>Individual verification targets</summary>

```sh
make check-imports     # enforce acyclic DAG and strict base + memory + kernels + vlib allow-list
make check-docs        # verify version parity, Markdown links, DRIFT counts, and Quick Start V snippet
make ext-probe         # verify external VMODULES consumer imports (GC default and -gc none)
make fmt               # verify V formatting across root, 6 submodules, and examples
make vet               # reject any v vet diagnostic
make test              # run all 14 unit/law suites + example (GC default)
make lsan              # run all test suites + example under -gc none + ASan/LSan/UBSan (0 leaks)
make tsan              # run concurrent immutable-reader suites under -gc none + ThreadSanitizer (0 races)
make lint              # run vlint policy check (gc_none = true, v_version = 0.5.3)
make drift-check       # validate .drift/ config, profile, and 7 contracts
make drift-gate        # execute tools/drift/tests/ bridge suite + contract mutants and run drift gate
make bridge-provenance # verify SHA-256 digests of vendored tools/drift/bridges/drift_v
```

</details>

GitHub Actions CI uses the organization-wide reusable workflow in
[`radoxv/.github`](https://github.com/radoxv/.github) (`v-library-ci.yml`):
docs-only PRs run fast documentation/changelog validation, while code PRs run
Linux and Windows native tests, `ext-probe`, `lsan`, `tsan`, `vlint` (using the
shared workflow's `latest` default),
and `bridge-provenance` under a single `ci-gate`. The local DRIFT gate is
separate from ordinary CI.

## Community & Support

- [Contributing](https://github.com/radoxv/.github/blob/main/CONTRIBUTING.md) · [Code of Conduct](https://github.com/radoxv/.github/blob/main/CODE_OF_CONDUCT.md)
- [Support](https://github.com/radoxv/.github/blob/main/SUPPORT.md) · [Security Reporting](.github/SECURITY.md) · [Changelog](CHANGELOG.md)
- Sponsor development on GitHub Sponsors: [rad-ox](https://github.com/sponsors/rad-ox)

## License

MIT License ([`LICENSE`](LICENSE)).
