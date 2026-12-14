# codec

[![CI](https://img.shields.io/github/actions/workflow/status/radoxv/codec/ci.yml?branch=main&label=CI&style=flat-square)](https://github.com/radoxv/codec/actions/workflows/ci.yml)
![V 0.5.3](https://img.shields.io/badge/V-0.5.3-5D87BF?style=flat-square)
[![License: MIT](https://img.shields.io/badge/license-MIT-455A64?style=flat-square)](LICENSE)
[![Sponsor](https://img.shields.io/badge/sponsor-rad--ox-EA4AAA?style=flat-square&logo=githubsponsors)](https://github.com/sponsors/rad-ox)

Schemas, bounded binary framing, strict JSON, Protobuf/CBOR codecs, pinned
Unicode text, streaming compression, and C ABI helpers for V.

- **Bounded decoders:** every reader, parser, and decompressor takes a `Limits` struct (max size, nesting depth, expansion ratio) and leaves cursors untouched on error.
- **Strict wire rules:** RFC 8259 JSON rejects BOMs, lone surrogates, and non-finite floats; varints require canonical encoding.
- **Small dependency graph:** builds with default GC or `-gc none` on top of `base`, `memory`, and `kernels`; Linux CI runs ASan/LSan/UBSan and TSan.

## Installation

Add `codec` and its direct dependencies to your `v.mod` (exact tested refs live in [`.github/workflows/ci.yml`](.github/workflows/ci.yml)):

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

Or install into `VMODULES`:

```sh
v install https://github.com/radoxv/base
v install https://github.com/radoxv/memory
v install https://github.com/radoxv/kernels
v install https://github.com/radoxv/codec
```

For verified multi-module installation from pinned release tarballs, see the
[organization distribution guide](https://github.com/radoxv/.github/blob/main/README.md#ecosystem-bill-of-materials-bom-and-clean-room-smoke-test)
([`ecosystem/versions.json`](https://github.com/radoxv/.github/blob/main/ecosystem/versions.json)
and [`tools/bootstrap_vmodules.py`](https://github.com/radoxv/.github/blob/main/tools/bootstrap_vmodules.py)).

## Quick Start

Frame a payload with CRC32C and parse strict JSON through a zero-copy view:

```v
module main

import base.errors
import codec
import codec.json as cjson

fn run() ! {
	lim := codec.Limits{
		max_frame_bytes:   4096
		max_nesting_depth: 16
		max_elements:      64
		max_string_bytes:  1024
	}

	mut wire := []u8{len: 64}
	n := codec.encode_frame_into(mut wire, 'ok!'.bytes(), .crc32c, lim)!
	frame, consumed := codec.decode_frame(wire[..n], .crc32c, lim)!
	assert consumed == n && frame.checksum_verified && frame.payload.len == 3

	jlim := cjson.JsonLimits{
		max_bytes:        4096
		max_depth:        16
		max_tokens:       128
		max_string_bytes: 256
		max_members:      64
	}
	mut doc := cjson.parse('{"sensor_id":42,"reading":19.5}'.bytes(), jlim, .reject)!
	defer {
		doc.destroy()
	}
	root := doc.root()!
	sid := root.get('sensor_id') or { return error('missing sensor_id') }
	assert sid.as_i64()! == 42
}

fn main() {
	run() or {
		errors.destroy_error(err)
		eprintln('codec quick start failed')
		exit(1)
	}
}
```

See [`examples/basic/main.v`](examples/basic/main.v) for all 7 modules (schemas,
Protobuf/CBOR, Unicode graphemes, LZ4 dictionaries, and C ABI interop, verified
leak-free under `-gc none` with `make lsan`).

## Modules

| Module | Import | Summary |
| :--- | :--- | :--- |
| [Codec](docs/modules/codec.md) | `import codec` | Bounded `Reader`/`Writer`, `Endianness`, `Limits`, canonical LEB128/ZigZag varints, CRC32C `FrameView`/`OwnedFrame` |
| [Schema](docs/modules/schema.md) | `import codec.schema` | `Schema`, compile-time `of[T]`, SHA-256 `fingerprint()`, compatibility checks, and `SchemaDiff` |
| [JSON](docs/modules/json.md) | `import codec.json` *(alias `as cjson` alongside `x.json2`)* | Strict RFC 8259 `Tokenizer`, zero-copy `JsonView`, duplicate-key policies, schema validation, canonical `Encoder` |
| [Schema Codec](docs/modules/schema_codec.md) | `import codec.schema_codec` | Compiles `codec.schema.Schema` into Protobuf wire and RFC 8949 §4.2 CBOR codecs, unknown-field policies, `Migration` |
| [Text](docs/modules/text.md) | `import codec.text` | Pinned Unicode `16.0.0` (frozen default) and `18.0.0` (`UnicodeProfile`) `TextView`, UAX #29 `GraphemeIter`, UAX #15 normalization with ASCII/`Quick_Check` fast paths, locale-aware comparison |
| [Compress](docs/modules/compress.md) | `import codec.compress` *(alias `as ccomp` alongside vlib `compress`)* | Pure-V DEFLATE, zlib, gzip, LZ4 Frame v1.6.1 (+ `Dictionary`), Snappy Framing, streaming `Decoder`, anti-zip-bomb `Limits` |
| [Interop](docs/modules/interop.md) | `import codec.interop` | C header (`interop/codec_abi.h`), `AbiVersion` negotiation, `CAbiLayout`, `ForeignBuffer`, `ForeignHandle`, `CallFrame` |

Columnar batches and queries live in `radoxv/query`.

## Documentation

- [Architecture & Import DAG](docs/architecture.md) · [API Design](docs/api-design.md)
- [Ownership & Lifetime (`-gc none`)](docs/ownership-lifetime.md) · [Mathematical Laws](docs/laws.md)
- [Behaviour Contracts (DRIFT)](docs/contract.md) · [Testing](docs/testing.md) · [Governance](docs/governance.md) · [Evidence](docs/evidence.md) · [Release Checklist](docs/release.md)

## Verification & Development

Pins live in [`.v-version`](.v-version), [`tools/v-commit`](tools/v-commit),
[`vlint.toml`](vlint.toml), [`tools/drift/cli-version`](tools/drift/cli-version),
and [`.github/workflows/ci.yml`](.github/workflows/ci.yml) (7 contracts / 75
cases, all owner-approved). Install `base`, `memory`, and `kernels` in
`~/.vmodules` or as sibling checkouts.

```sh
V_C_ERROR_BUG_REPORT_DISABLED=1 make check   # full local verification gate
make package                                  # reproducible source archive and SHA256SUMS in .build/dist
```

<details>
<summary>Individual verification targets</summary>

```sh
make check-imports     # enforce acyclic DAG and base + memory + kernels allow-list
make check-docs        # version parity, Markdown links, DRIFT counts, Quick Start check
make ext-probe         # external VMODULES consumer build (GC default and -gc none)
make fmt               # check V formatting
make vet               # reject any v vet diagnostic
make test              # run all 14 unit/law suites + example (GC default)
make lsan              # run suites + example under -gc none + ASan/LSan/UBSan
make tsan              # run concurrent suites under -gc none + ThreadSanitizer
make lint              # run vlint against vlint.toml
make drift-check       # validate .drift/ config, profile, and 7 contracts
make drift-gate        # run bridge suite + contract mutants + drift gate
make bridge-provenance # verify SHA-256 digests of vendored tools/drift/bridges/drift_v
```

</details>

Shared CI in [`radoxv/.github`](https://github.com/radoxv/.github) runs docs
checks, native Linux/Windows tests, Linux ASan/LSan/UBSan and TSan checks,
`vlint`, and DRIFT schema validation. The mutation-backed DRIFT gate runs
locally and on protected releases.

## Community & Support

- [Contributing](https://github.com/radoxv/.github/blob/main/CONTRIBUTING.md) · [Code of Conduct](https://github.com/radoxv/.github/blob/main/CODE_OF_CONDUCT.md)
- [Support](https://github.com/radoxv/.github/blob/main/SUPPORT.md) · [Security reporting](.github/SECURITY.md) · [Changelog](CHANGELOG.md)
- Sponsor development on GitHub Sponsors: [rad-ox](https://github.com/sponsors/rad-ox)

## License

MIT — see [`LICENSE`](LICENSE).
