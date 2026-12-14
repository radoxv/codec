# API Design Guidelines — `radoxv/codec`

Concise design rules and review checklist for public APIs in `radoxv/codec`
(Design Standard 0.2). Approved behavioural contracts live in
`.drift/contracts/codec-*.toml`; this document governs API ergonomics and
consistency.

## 1. Core Principles

1. **Native first.** Prefer V primitives (`[]u8`, `string`, `?T`, `!T`,
   `IError`, `io.Reader`, `io.Writer`) and reuse `radoxv/base`, `radoxv/memory`,
   and `radoxv/kernels` before adding new abstractions.
2. **Concrete types before interfaces.** Use concrete cursors (`Reader`,
   `Writer`, `Tokenizer`, `Encoder`, `Compressor`, `Decoder`) and plain
   non-boxed function pointers (`ForeignFreeFn`, `ForeignCallFn`) instead of
   universal interfaces or boxed closures.
3. **Mechanism over policy.** Every policy and tag enum (`Endianness`,
   `ChecksumPolicy`, `FieldKind`, `FieldRequirement`, `IdPolicy`,
   `CompatibilityDirection`, `TypeEvolutionPolicy`, `DuplicateKeyPolicy`,
   `EscapePolicy`, `KeyOrderPolicy`, `TokenKind`, `ValueKind`, `WireFormat`,
   `UnknownFieldPolicy`, `DeterminismPolicy`, `LossyPolicy`,
   `UnicodeProfile`, `NormalizationForm`, `CollationMode`, `Algorithm`, `Level`, `DecoderState`,
   `AbiTag`) starts with `.unset = 0` and fails closed.
4. **Fail-closed zero values and explicit `Limits`.** Struct zero values
   (`Limits{}`, `JsonLimits{}`, `SchemaLimits{}`, `TextLimits{}`,
   `compress.Limits{}`, `AbiVersion{}`, `SchemaVersion{}`) are rejected rather
   than silently substituting hidden limits.
5. **Distinguish absence, clean EOF, and corruption.**
   - Ordinary local absence returns `?T` (`Schema.field`, `JsonView.get`,
     `JsonView.at`, `TextView.find`, `Record.get_*`).
   - Fallible streaming cursors return `!(T, bool)` (`read_next_frame`,
     `read_frame_from`, `Tokenizer.next`), where `false` means clean end of
     stream and errors report truncation, syntax/UTF-8 corruption, or limits.
6. **Visible costs and lifetimes.** Borrowed views (`FrameView`, `FieldView`,
   `JsonView`, `TextView`, `CBytesView`) never allocate and have no `destroy()`.
   Single-owner heap types expose idempotent `destroy()` / `close()`. Zero-alloc
   `*_into` functions write into caller buffers alongside owned convenience
   helpers.
7. **Scoped error atomicity.** Any failing **in-memory** cursor read/write,
   buffer `*_into` encoder, schema check, or migration leaves observable cursor
   positions and destination slices unchanged. Streaming transport I/O
   (`read_frame_from`, `write_frame_to`) and streaming `compress.Decoder` /
   `decode_into` cannot retract bytes already transferred over a transport or
   written incrementally and explicitly document their failure state (see
   [docs/ownership-lifetime.md](ownership-lifetime.md)).
8. **Acyclic minimal dependencies.** Production modules depend strictly on
   `radoxv/base`, `radoxv/memory`, `radoxv/kernels`, and audited V `vlib`,
   enforced by `python3 tools/check_imports.py`.

## 2. Public Naming Dictionary

Use English `snake_case` for functions/fields and `PascalCase` for types.

| Verb / Name | Normative meaning | Avoid using for |
| --- | --- | --- |
| `new_*` / `compile` / `plan_*` | Construct local state or compiled plan | Opening files or loading shared libraries |
| `load_native_trusted` | Open a native shared library across an explicit non-isolated ABI boundary | Generic allocation or sandboxed execution |
| `adopt_foreign_buffer` | Wrap foreign-allocated memory with matching `ForeignFreeFn` | Copying or allocating V memory |
| `view` / `as_view` / `bytes_view` | Borrowed zero-copy view tied to owner lifetime | Heap copy or independent snapshot |
| `*_into` | Write encoded/normalized/copied output into caller buffer | Implicit heap allocation |
| `read_*` / `write_*` | Bounded binary cursor operations (error-atomic) | Unbounded auto-growing streams |
| `encode` / `decode` | Translate between structured/raw values and wire bytes | Domain business-policy enforcement |
| `parse` / `validate_*` | Parse or validate untrusted bytes without silent repair | Mutating or normalizing input silently |
| `normalize` | Transform text into canonical UAX #15 form | Validating arbitrary untrusted encodings |
| `compatible` / `diff` | Compare schemas directionally without mutating either schema | Automatically migrating live data |
| `next` | Advance a native (`?T`) or fallible (`!(T, bool)`) iterator/cursor | Stateless repeatable indexing |
| `close` / `destroy` | Idempotent teardown releasing heap or OS/foreign resources | Resetting a cursor for reuse |

## 3. API Review Checklist

- [ ] Native V/`vlib` and `base`/`memory`/`kernels` types reused where applicable.
- [ ] All policies have `.unset = 0` and all `Limits`/version zero values fail closed.
- [ ] Untrusted lengths, depths, ratios, and combining runs are checked before allocation.
- [ ] Clean EOF, ordinary absence (`none`), truncation, corruption, and limit errors are distinct and coded in `30000..30699` with `base.errors.Code` categories.
- [ ] Borrowed view lifetimes and single-owner `destroy()`/`close()` semantics are verified under `make lsan` (0 leaks) and `make lint`.
- [ ] Internal and external imports pass `make check-imports` with 0 cycles.
- [ ] Unit/negative/boundary tests, pinned-seed law tests, module docs, and DRIFT contracts stay synchronized.
