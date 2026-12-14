# AGENTS.md — radoxv/codec

Explicit-policy V library for authoritative schemas, bounded binary framing,
strict RFC 8259 JSON, Protobuf/CBOR schema codecs, pinned Unicode 16.0.0/18.0.0 text,
bounded streaming compression, and C ABI interop (pinned compiler in
`.v-version` and `tools/v-commit`). `codec.v` (with `reader.v`, `writer.v`,
`varint.v`, `frame.v`) is the root module; `schema`, `json`, `schema_codec`,
`text`, `compress`, and `interop` are submodules.

## Read by task

- **Orient:** start with `README.md`, the target module, and its tests. Query
  `drift recall query` when available.
- **Public API:** read `docs/api-design.md` and `docs/modules/<module>.md`.
- **Ownership, `-gc none`, or FFI/interop rules:** read
  `docs/ownership-lifetime.md` and `docs/laws.md`.
- **Covered behaviour:** read the relevant `.drift/contracts/codec-<module>.toml`
  (`codec-core.toml` for the root) and follow `docs/contract.md`.
- **V compiler or `vlib` bugs:** follow the
  [upstream V guide](https://github.com/radoxv/.github/blob/main/docs/upstream-v.md).

## Hard invariants

- Keep imports acyclic: `radoxv/base`, `radoxv/memory`, and `radoxv/kernels`
  are the sole external runtime dependencies; DRIFT is test-only. Never import
  `collections`, `tasks`, `flow`, `storage`, `query`, `wire`, `ai`, `check`, or
  bare `json`/`compress` inside the repo. Run `make check-imports`.
- Fail closed on `.unset` policies, invalid zero values, missing `Limits`,
  UTF-8 BOM, lone UTF-16 surrogates, non-finite floats, non-canonical varints,
  decompression bombs, and unacknowledged native loading. Errors must leave
  cursors and destination buffers unchanged.
- Keep unsafe code and FFI strictly confined (`codec.interop` and explicit
  byte-view boundaries). Never pass unstable V types across C ABI, never free
  foreign memory with V's `free()`, and never wrap leaking `vlib/compress/*` or
  `vlib/crypto.sha256` under `-gc none`.
- Under `-gc none`, make every owning type's `destroy()` / `close()` idempotent,
  release `IError` via `errors.destroy_error(err)` (and empty `io.Eof` boxes via
  `free(err._object)`), isolate narrow-scalar Result unwraps (`!u8`, `!u16`,
  `!u32`, `!i16`, `!i32`, `!bool`) when owning structs live in the same function
  (`vlang/v#33658`), avoid `os.stat` (`vlang/v#33522`), and free any Windows
  `to_wide()` buffers (`vlang/v#33659`). Always set
  `V_C_ERROR_BUG_REPORT_DISABLED=1`.
- Never weaken tests or oracles, fabricate or reuse stale evidence, edit trust
  roots, or run `drift approve` on the owner's behalf.
- Update `CHANGELOG.md` under `## [Unreleased]` for code, build, and contract
  PRs unless `skip-changelog` is applied. On green code PRs, consider a
  [Countergreen](https://github.com/rad-ox/countergreen) review before merge.
  Use [Assertide](https://github.com/rad-ox/assertide) to check scoped claims
  against their evidence; it does not authorize merges.

## Verify

- Targeted: `make check-imports`, `make check-docs`, `make ext-probe`,
  `make fmt`, `make vet`, `make test`, `make lsan`, `make tsan`, `make lint`.
- Full: `make check` adds DRIFT contract checks, DRIFT gate with contract
  mutants, and bridge provenance checks.
