SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
export V_C_ERROR_BUG_REPORT_DISABLED := 1

# Verified compiler baseline is pinned in .v-version and tools/v-commit.
# If bootstrapping a local compiler archive under .toolchain/v, verify its
# SHA-256 before extraction and remove .toolchain/v/AGENTS.md after unzipping.
V ?= $(or $(wildcard .toolchain/v/v),$(shell command -v v))
VLINT ?= $(shell command -v vlint)
DRIFT ?= $(shell command -v drift)
VERSION := $(shell sed -n "s/^[[:space:]]*version: '\(.*\)'[[:space:]]*$$/\1/p" v.mod)
EPOCH := $(shell git log -1 --format=%ct 2>/dev/null || date +%s)
OUT ?= .build/dist
BIN ?=
MODULE_DIRS := schema json schema_codec text compress interop
FMT_TARGETS := $(wildcard *.v) $(MODULE_DIRS) examples
VMOD_ROOT := $(CURDIR)/.build/vmodules
VMODULES_PATH := $(VMOD_ROOT):$(shell dirname '$(CURDIR)'):$(HOME)/.vmodules

# interop/interop.v and the const-only grapheme_dfa and unicode_quick_check
# tables emit no line points. V 0.5.3 emits only function points for json/json.v.
COVERAGE_FILES := codec.v compress/compress.v compress/deflate.v compress/dict.v \
	compress/limits.v compress/lz4.v compress/snappy.v frame.v interop/abi.v \
	interop/foreign_buffer.v interop/marshal.v interop/native_loader.v json/encoder.v \
	json/f64_parse.v json/schema_validate.v json/tokenizer.v json/view.v reader.v \
	schema/compat.v schema/fingerprint.v schema/reflect.v schema/schema.v \
	schema_codec/cbor.v schema_codec/migration.v schema_codec/protobuf_wire.v \
	schema_codec/schema_codec.v text/grapheme.v text/locale.v text/normalize.v \
	text/profiles.v text/text.v text/unicode_tables.v text/unicode_u18_overrides.v \
	text/utf8.v varint.v writer.v

.PHONY: vmod-shim test coverage fmt vet lsan tsan lint check-imports check-docs ext-probe drift-check drift-gate bridge-provenance check package clean

vmod-shim:
	@mkdir -p '$(VMOD_ROOT)'
	@ln -sfn '$(CURDIR)' '$(VMOD_ROOT)/codec'

test: vmod-shim
	V='$(V)' VMODULES='$(VMODULES_PATH)' python3 tools/test.py

coverage: vmod-shim
	rm -rf -- .build/cover
	mkdir -p .build/cover
	V_C_ERROR_BUG_REPORT_DISABLED=1 VMODULES='$(VMODULES_PATH)' '$(V)' -coverage .build/cover test $(wildcard *_test.v) $(MODULE_DIRS)
	'$(V)' cover --json .build/cover/report.json .build/cover
	@expected=(); for file in $(COVERAGE_FILES); do \
		path=$$(realpath -e -- "$$file"); expected+=(--expect "$$path"); \
	done; python3 tools/check_v_coverage.py .build/cover/report.json --fail-under 62 "$${expected[@]}"

fmt:
	'$(V)' fmt -verify $(FMT_TARGETS)

vet: vmod-shim
	V='$(V)' VMODULES='$(VMODULES_PATH)' python3 tools/test.py --vet

# Compile and run every module test binary AND public example directly under
# -gc none + ASan/LSan/UBSan to verify 0 leaks without instrumenting vtest.
lsan: vmod-shim
	@mkdir -p .build/lsan
	@mapfile -t test_files < <(find . -maxdepth 2 \( -name '*_test.v' \) ! -path './tools/*' ! -path './.build/*' ! -path './.vendor/*' | sed 's|^\./||' | sort); \
	if [ "$${#test_files[@]}" -eq 0 ]; then echo "no *_test.v files found" >&2; exit 1; fi; \
	for f in "$${test_files[@]}"; do \
		slug="$${f%.v}"; \
		slug="$${slug//\//_}"; \
		out=".build/lsan/$$slug"; \
		echo "[lsan] $$f"; \
		VMODULES='$(VMODULES_PATH)' '$(V)' -nocache -skip-running -gc none -cc gcc -cflags '-O0 -fsanitize=address,leak,undefined' -o "$$out" "$$f"; \
		ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 LSAN_OPTIONS=exitcode=23 \
		UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 "$$out"; \
	done
	@shopt -s nullglob; examples=(examples/*/main.v); \
	if [ "$${#examples[@]}" -eq 0 ]; then echo "no examples/*/main.v files found" >&2; exit 1; fi; \
	for f in "$${examples[@]}"; do \
		dir="$${f%/main.v}"; \
		out=".build/lsan/$${dir//\//_}"; \
		echo "[lsan] $$f"; \
		VMODULES='$(VMODULES_PATH)' '$(V)' -nocache -gc none -cc gcc -cflags '-O0 -fsanitize=address,leak,undefined' -o "$$out" "$$dir"; \
		ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 LSAN_OPTIONS=exitcode=23 \
		UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 "$$out" >/dev/null; \
	done

# Concurrent immutable-reader suites (shared Schema, JsonDocument, Unicode profiles, Dictionary) under ThreadSanitizer.
# Disable ASLR for GCC TSan's shadow memory.
TSAN_TESTS := schema/schema_test.v json/json_test.v text/text_test.v compress/compress_test.v

tsan: vmod-shim
	@mkdir -p .build/tsan
	@for f in $(TSAN_TESTS); do \
		slug="$${f%.v}"; \
		out=".build/tsan/$${slug//\//_}"; \
		echo "[tsan] $$f"; \
		VMODULES='$(VMODULES_PATH)' '$(V)' -nocache -skip-running -gc none -cc gcc -cflags '-O0 -fsanitize=thread' -o "$$out" "$$f"; \
		TSAN_OPTIONS=halt_on_error=1 setarch "$$(uname -m)" -R "$$out"; \
	done

# Verify external VMODULES consumer can import, link (interop/codec_abi.h), and execute codec + all 6 submodules
# alongside vlib x.json2 and vlib compress.zlib without name shadowing under GC default and -gc none.
ext-probe: vmod-shim
	@tmp=$$(mktemp -d); \
	trap 'rm -rf "$$tmp"' EXIT; \
	printf 'module main\nimport compress.zlib as vzlib\nimport x.json2\nimport base.errors\nimport memory\nimport kernels.bits\nimport kernels.bytes as kbytes\nimport codec\nimport codec.schema\nimport codec.json as cjson\nimport codec.schema_codec\nimport codec.text\nimport codec.compress as ccomp\nimport codec.interop\nfn check_u32_le(data []u8, lim codec.Limits) ! {\n\tmut r := codec.new_reader(data, .little, lim)!\n\tassert r.read_u32()! == 0x12345678\n}\nfn probe() ! {\n\t_ = vzlib.compress\n\t_ = json2.Any(1)\n\t_ = memory.version\n\t_ = bits.crc32c_poly\n\tassert codec.version == \x27$(VERSION)\x27\n\tlim := codec.Limits{ max_frame_bytes: 1024, max_nesting_depth: 16, max_elements: 64, max_string_bytes: 256 }\n\tmut buf := []u8{len: 32}\n\tdefer { unsafe { buf.free() } }\n\tmut w := codec.new_writer_into(mut buf, .little, lim)!\n\tw.write_u32(0x12345678)!\n\tcheck_u32_le(w.bytes_view(), lim)!\n\tmut s := schema.new_schema(\x27Probe\x27, schema.SchemaVersion{ major: 1 }, [schema.FieldSpec{ id: 1, name: \x27id\x27, kind: .u64_t, requirement: .required }], schema.SchemaLimits{ max_fields: 16, max_name_bytes: 64 })!\n\tdefer { s.destroy() }\n\t_ = s.fingerprint()!\n\tjlim := cjson.JsonLimits{ max_bytes: 1024, max_depth: 16, max_tokens: 128, max_string_bytes: 256, max_members: 64 }\n\traw_json := [u8(`{`), `"`, `a`, `"`, `:`, `1`, `}`]\n\tdefer { unsafe { raw_json.free() } }\n\tmut doc := cjson.parse(raw_json, jlim, .reject)!\n\tdefer { doc.destroy() }\n\troot := doc.root()!\n\ta := root.get(\x27a\x27) or { return error(\x27missing\x27) }\n\tassert a.as_i64()! == 1\n\tmut cc := schema_codec.compile(&s, .protobuf_wire, .canonical, .reject, lim)!\n\tdefer { cc.destroy() }\n\ttv := text.view(\x27hello\x27)!\n\tassert tv.codepoint_count() == 5\n\tassert text.UnicodeProfile.u16_0.table_hash_hex()! != text.UnicodeProfile.u18_0.table_hash_hex()!\n\tmut t_norm := text.normalize_with_profile(tv, .nfc, .u18_0, text.TextLimits{ max_output_bytes: 64, max_combining_run: 8 })!\n\tdefer { t_norm.destroy() }\n\tassert t_norm.as_str() == \x27hello\x27\n\tclim := ccomp.Limits{ max_input_bytes: 1024, max_output_bytes: 4096, max_expansion_ratio: 100, min_ratio_check_bytes: 64, max_memory_bytes: 65536, max_dictionary_bytes: 4096 }\n\torig := [u8(`a`), `b`, `c`, `a`, `b`, `c`]\n\tdefer { unsafe { orig.free() } }\n\tmut enc := ccomp.encode(orig, .lz4_frame, .fast, clim)!\n\tdefer { enc.destroy() }\n\tmut dec := ccomp.decode(enc.bytes(), .lz4_frame, clim)!\n\tdefer { dec.destroy() }\n\tassert kbytes.equal_bytes(dec.bytes(), orig)\n\tmut lay := interop.c_abi_layout(&s)!\n\tdefer { lay.destroy() }\n\tassert lay.size_bytes() == 8\n}\nfn main() {\n\tprobe() or {\n\t\terrors.destroy_error(err)\n\t\teprintln(\x27ext-probe failed\x27)\n\t\texit(1)\n\t}\n}\n' > "$$tmp/ext_probe.v"; \
	(cd "$$tmp" && VMODULES='$(VMODULES_PATH)' '$(V)' -W run ext_probe.v && VMODULES='$(VMODULES_PATH)' '$(V)' -W -gc none run ext_probe.v)

lint:
	@test -n '$(VLINT)' || { echo 'vlint not found in PATH' >&2; exit 2; }
	'$(VLINT)' check-config --config vlint.toml .
	'$(VLINT)' --config vlint.toml --fail-on-warn --check-suppressions .

check-imports:
	python3 tools/check_imports.py

check-docs: vmod-shim
	V='$(V)' VMODULES='$(VMODULES_PATH)' python3 tools/check_docs.py --check-snippets

drift-check:
	@test -n '$(DRIFT)' || { echo 'drift not found in PATH' >&2; exit 2; }
	'$(DRIFT)' check .drift

drift-gate: vmod-shim bridge-provenance
	@test -n '$(DRIFT)' || { echo 'drift not found in PATH' >&2; exit 2; }
	@rm -rf .build/events .build/mut-events .build/resolved
	@mkdir -p .build/resolved .build/events .build/mut-events
	'$(DRIFT)' show .drift/contracts --as json --out .build/resolved >/dev/null
	'$(DRIFT)' mutants .drift/contracts --out .build/mutants.json >/dev/null
	VJOBS=1 VMODULES='$(VMODULES_PATH):$(CURDIR)/tools/drift/bridges' DRIFT_CLI='$(DRIFT)' \
		DRIFT_RESOLVED=.build/resolved DRIFT_EVENTS=.build/events \
		DRIFT_MUTANTS=.build/mutants.json DRIFT_MUTATION_EVENTS=.build/mut-events \
		'$(V)' -W -gc none test tools/drift/tests
	'$(DRIFT)' gate .drift/contracts --events .build/events \
		--mutants .build/mutants.json --mutation-events .build/mut-events --explain

bridge-provenance:
	sha256sum -c --quiet tools/drift/bridges/drift_v/PROVENANCE.sha256

check: check-imports check-docs ext-probe fmt vet test lsan tsan lint drift-check drift-gate bridge-provenance

package:
	tools/package.sh codec '$(VERSION)' '$(EPOCH)' '$(OUT)' $(if $(BIN),'$(BIN)')

clean:
	rm -rf .build dist
