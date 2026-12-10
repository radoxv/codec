# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| Latest release | Yes |

## Reporting a Vulnerability

Do not disclose vulnerabilities in public issues, discussions, or pull requests.
Use one of these private channels:

1. [GitHub Private Vulnerability Reporting](https://github.com/radoxv/codec/security/advisories/new).
2. Email `rad-ox@users.noreply.github.com` with `[SECURITY] codec` in the subject.

Include the affected version, OS and architecture, V version (`v version`),
a minimal reproduction, and the impact and conditions needed to trigger it.

## Security Model and Verification

- **Minimal acyclic dependencies.** All 7 modules depend exclusively on
  `radoxv/base`, `radoxv/memory`, `radoxv/kernels`, and audited V `vlib`
  (`.v-version`), enforced by `python3 tools/check_imports.py`.
- **Untrusted input bounds.** Binary frames, JSON documents, Protobuf/CBOR
  records, Unicode combining runs, and compressed streams enforce explicit
  anti-DoS `Limits` (length, nesting depth, token count, expansion ratio,
  memory budget) before allocating output buffers.
- **Native plugin honesty.** `codec.interop.load_native_trusted` is an ABI
  boundary, not a sandbox. Never load untrusted native libraries in-process.
- **Manual-memory safety.** `make lsan` verifies 0 leaks and 0 ASan/UBSan
  findings under `-gc none`, `make tsan` checks concurrent immutable readers,
  and `vlint` enforces `VL001`–`VL046`.
- **Offline verification.** The Makefile exports
  `V_C_ERROR_BUG_REPORT_DISABLED=1` so V checks never upload compile snippets.
  `make bridge-provenance` checks the vendored MIT DRIFT V bridge against
  `tools/drift/bridges/drift_v/PROVENANCE.sha256`.
