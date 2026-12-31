module interop

import base.errors
import codec.schema
import os

struct FreeRecord {
mut:
	calls    int
	last_ptr voidptr
	last_len u64
	last_ctx voidptr
}

type LayoutOracleFn = fn (&u64)
type HeaderGuardsFn = fn () i32

fn mock_free_callback(ptr voidptr, len u64, ctx voidptr) {
	if ctx == unsafe { nil } {
		return
	}
	mut rec := unsafe { &FreeRecord(ctx) }
	rec.calls++
	rec.last_ptr = ptr
	rec.last_len = len
	rec.last_ctx = ctx
}

fn foreign_add_i32(args &AbiArg, argc i32, out &AbiArg, ctx voidptr) i32 {
	_ = ctx
	if argc != 2 || args == unsafe { nil } || out == unsafe { nil } {
		return i32(AbiStatus.invalid_input)
	}
	a0 := unsafe { args[0] }
	a1 := unsafe { args[1] }
	v0 := a0.as_i32() or {
		errors.destroy_error(err)
		return i32(AbiStatus.invalid_input)
	}
	v1 := a1.as_i32() or {
		errors.destroy_error(err)
		return i32(AbiStatus.invalid_input)
	}
	unsafe {
		*out = arg_i32(v0 + v1)
	}
	return 0
}

fn foreign_return_status(args &AbiArg, argc i32, out &AbiArg, ctx voidptr) i32 {
	_ = args
	_ = argc
	_ = out
	if ctx == unsafe { nil } {
		return i32(AbiStatus.internal)
	}
	return unsafe { *(&i32(ctx)) }
}

fn test_c_abi_struct_sizes() {
	assert sizeof(C.CodecAbiDescriptor) == 16
	assert sizeof(C.CodecAbiArg) == 24
	assert sizeof(C.CodecCBytesView) == 16
	assert sizeof(AbiArg) == 24
	assert sizeof(CBytesView) == 16
}

fn test_abi_version_negotiation() {
	new_abi_version(0, 1, 0, 123) or {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
		return
	}
	assert false
}

fn test_abi_version_directional_and_high_bit_hash() {
	h := u64(0x8000000012345678)
	h_diff_high := u64(0x0000000012345678)
	p := new_abi_version(1, 2, 3, h) or {
		errors.destroy_error(err)
		assert false
		return
	}
	c_ok := new_abi_version(1, 1, 0, h) or {
		errors.destroy_error(err)
		assert false
		return
	}
	c_too_new := new_abi_version(1, 3, 0, h) or {
		errors.destroy_error(err)
		assert false
		return
	}
	c_high_mismatch := new_abi_version(1, 1, 0, h_diff_high) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert p.compatible(c_ok)
	assert !p.compatible(c_too_new)
	p.check_compatible(c_ok) or {
		errors.destroy_error(err)
		assert false
	}
	p.check_compatible(c_high_mismatch) or {
		assert errors.code_of(err) == err_abi_incompatible
		assert errors.category_of(err) == .conflict
		errors.destroy_error(err)
		return
	}
	assert false
}

fn test_c_abi_layout_golden_and_unsupported() {
	lim := schema.SchemaLimits{
		max_fields:     16
		max_name_bytes: 64
	}
	ver := schema.SchemaVersion{
		major: 1
	}
	fields1 := [
		schema.FieldSpec{
			id:          3
			name:        'c'
			kind:        .i32_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          1
			name:        'a'
			kind:        .u8_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'b'
			kind:        .u64_t
			requirement: .required
		},
	]
	defer {
		unsafe {
			fields1.free()
		}
	}
	mut s := schema.new_schema('Golden', ver, fields1, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		s.destroy()
	}

	mut lay := c_abi_layout(&s) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		lay.destroy()
	}

	assert lay.size_bytes() == 24
	assert lay.alignment() == 8
	assert lay.stride_bytes() == 24
	assert lay.padding_bytes() == 11
	assert lay.field_count() == 3
	o0 := lay.field_offset(0) or {
		errors.destroy_error(err)
		assert false
		return
	}
	o1 := lay.field_offset(1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	o2 := lay.field_offset(2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert o0 == 0
	assert o1 == 8
	assert o2 == 16
	assert lay.layout_hash() == u64(0x5aff2e12674f079a)

	// Reject .string_t and .bytes_t
	fields2 := [
		schema.FieldSpec{
			id:          1
			name:        's'
			kind:        .string_t
			requirement: .required
		},
	]
	defer {
		unsafe {
			fields2.free()
		}
	}
	mut s_str := schema.new_schema('WithStr', ver, fields2, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		s_str.destroy()
	}
	mut bad_lay := c_abi_layout(&s_str) or {
		assert errors.code_of(err) == err_layout_unsupported
		assert errors.category_of(err) == .unsupported
		errors.destroy_error(err)
		return
	}
	bad_lay.destroy()
	assert false
}

fn test_foreign_buffer_once_only_and_validation() {
	mut rec := FreeRecord{}
	mut raw := [u8(`h`), `i`, `!`]
	defer {
		unsafe {
			raw.free()
		}
	}

	// Nil free_fn rejected
	mut nil_free_err := false
	adopt_foreign_buffer(raw.data, 3, unsafe { ForeignFreeFn(nil) }, &rec, 64) or {
		assert errors.code_of(err) == err_missing_free_fn
		assert errors.category_of(err) == .invalid_input
		errors.destroy_error(err)
		nil_free_err = true
		ForeignBuffer{}
	}
	assert nil_free_err
	assert rec.calls == 0

	// Nil ptr with len > 0 rejected, free_fn NOT called
	mut nil_ptr_err := false
	adopt_foreign_buffer(unsafe { nil }, 3, mock_free_callback, &rec, 64) or {
		assert errors.code_of(err) == err_invalid_buffer
		errors.destroy_error(err)
		nil_ptr_err = true
		ForeignBuffer{}
	}
	assert nil_ptr_err
	assert rec.calls == 0

	// Limit exceeded rejected, free_fn NOT called
	mut lim_err := false
	adopt_foreign_buffer(raw.data, 10, mock_free_callback, &rec, 4) or {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
		lim_err = true
		ForeignBuffer{}
	}
	assert lim_err
	assert rec.calls == 0

	// Valid adoption
	mut fb := adopt_foreign_buffer(raw.data, 3, mock_free_callback, &rec, 64) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert fb.len() == 3
	assert !fb.is_closed()
	sl := fb.as_slice() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert sl.len == 3 && sl[0] == `h` && sl[2] == `!`

	mut dst := []u8{len: 4}
	defer {
		unsafe {
			dst.free()
		}
	}
	copied := fb.copy_into(mut dst) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert copied == 3 && dst[0] == `h` && dst[1] == `i` && dst[2] == `!`

	fb.close()
	fb.close()
	fb.destroy()
	assert fb.is_closed()
	assert fb.len() == 0
	assert rec.calls == 1
	assert rec.last_ptr == raw.data
	assert rec.last_len == 3

	// Post-close rejected
	mut post_close_err := false
	fb.as_slice() or {
		assert errors.code_of(err) == err_closed
		errors.destroy_error(err)
		post_close_err = true
		[]u8{}
	}
	assert post_close_err

	// Zero-length buffer still invokes free_fn once on close()
	mut rec0 := FreeRecord{}
	mut fb0 := adopt_foreign_buffer(unsafe { nil }, 0, mock_free_callback, &rec0, 64) or {
		errors.destroy_error(err)
		assert false
		return
	}
	fb0.close()
	fb0.close()
	assert rec0.calls == 1
	assert rec0.last_len == 0
}

fn test_native_loader_fail_closed_boundaries() {
	// Missing acknowledgement
	mut no_ack_err := false
	load_native_trusted('/nonexistent.so', TrustBoundaryOptions{
		acknowledge_untrusted_code_not_isolated: false
	}) or {
		assert errors.code_of(err) == err_trust_not_acked
		errors.destroy_error(err)
		no_ack_err = true
		ForeignHandle{}
	}
	assert no_ack_err

	// Missing library
	load_native_trusted('/definitely_missing_codec_interop_test_lib_12345.so', TrustBoundaryOptions{
		acknowledge_untrusted_code_not_isolated: true
	}) or {
		assert errors.code_of(err) == err_load_failed
		assert errors.category_of(err) == .unavailable
		errors.destroy_error(err)
		return
	}
	assert false
}

fn assert_native_load_error(path string, opts TrustBoundaryOptions, expected int) {
	if mut handle := load_native_trusted(path, opts) {
		handle.destroy()
		assert false
	} else {
		assert errors.code_of(err) == expected
		errors.destroy_error(err)
	}
}

fn test_native_loader_rejects_malformed_path_and_probe_config() {
	trusted := TrustBoundaryOptions{ acknowledge_untrusted_code_not_isolated: true }
	bad_paths := ['', '\xc2', '\xc2A', '\xe2\x82', '\xe2\x82A', '\xe0\x80\x80', '\xed\xa0\x80',
		'\xf0\x90\x80', '\xf0\x90\x80A', '\xf0\x80\x80\x80', '\xf4\x90\x80\x80', '\xff']!
	for path in bad_paths {
		assert_native_load_error(path, trusted, err_invalid_policy)
	}
	assert_native_load_error('lib\x00.so', trusted, err_interior_nul)
	long_path := 'a'.repeat(max_native_path_bytes + 1)
	defer {
		unsafe { long_path.free() }
	}
	assert_native_load_error(long_path, trusted, err_limit_exceeded)
	assert_native_load_error('/missing', TrustBoundaryOptions{
		...trusted
		require_abi_symbol: 'probe'
	}, err_invalid_policy)
	assert_native_load_error('/missing', TrustBoundaryOptions{
		...trusted
		expected_abi:       AbiVersion{ major: 1 }
		require_abi_symbol: 'bad symbol'
	}, err_invalid_policy)
}

fn C.dlopen(path &char, flags i32) voidptr

fn assert_linux_plugin_loaded(path string, expected bool) {
	$if linux {
		handle := C.dlopen(&char(path.str), C.RTLD_NOLOAD | C.RTLD_LAZY)
		loaded := handle != unsafe { nil }
		if loaded {
			status := C.codec_abi_dl_close(handle)
			assert status == 0
		}
		assert loaded == expected
	}
}

fn test_marshal_c_bytes_and_nul_terminated() {
	mut dst := [u8(`A`), `A`, `A`, `A`]
	defer {
		unsafe {
			dst.free()
		}
	}
	src_nul := [u8(`x`), 0, `y`]
	defer {
		unsafe {
			src_nul.free()
		}
	}
	mut nul_err := false
	to_c_nul_terminated_into(src_nul, mut dst) or {
		assert errors.code_of(err) == err_interior_nul
		errors.destroy_error(err)
		nul_err = true
		0
	}
	assert nul_err
	assert dst[0] == `A` && dst[1] == `A` && dst[2] == `A` && dst[3] == `A`

	src_big := [u8(`a`), `b`, `c`, `d`]
	defer {
		unsafe {
			src_big.free()
		}
	}
	mut small_err := false
	to_c_nul_terminated_into(src_big, mut dst) or {
		assert errors.code_of(err) == err_buffer_too_small
		errors.destroy_error(err)
		small_err = true
		0
	}
	assert small_err
	src_ok := [u8(`o`), `k`]
	defer {
		unsafe {
			src_ok.free()
		}
	}
	n := to_c_nul_terminated_into(src_ok, mut dst) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert n == 3 && dst[0] == `o` && dst[1] == `k` && dst[2] == 0

	copied := from_c_bytes(dst.data, 2, 16) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe {
			copied.free()
		}
	}
	assert copied.len == 2 && copied[0] == `o` && copied[1] == `k`
}

fn call_add_and_check(cf &CallFrame, func ForeignCallFn, expected i32) {
	res := cf.call(func, unsafe { nil }) or {
		errors.destroy_error(err)
		assert false
		return
	}
	val := res.as_i32() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert val == expected
}

fn test_call_frame_and_abi_status() {
	assert status_from_i32(0) == .ok
	assert status_from_i32(-1) == .invalid_input
	assert status_from_i32(-6) == .limit_exceeded
	assert status_from_i32(-10) == .canceled
	assert status_from_i32(-11) == .timeout
	assert status_from_i32(7) == .internal
	assert status_from_i32(-99) == .unknown

	mut cf := new_call_frame(2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		cf.destroy()
	}

	cf.push(arg_i32(17)) or {
		errors.destroy_error(err)
		assert false
		return
	}
	cf.push(arg_i32(25)) or {
		errors.destroy_error(err)
		assert false
		return
	}
	// Overflow rejected atomically
	mut ovf_err := false
	cf.push(arg_i32(99)) or {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
		ovf_err = true
	}
	assert ovf_err
	assert cf.len() == 2

	call_add_and_check(&cf, foreign_add_i32, 42)

	mut st_code := i32(-6)
	cf.call(foreign_return_status, &st_code) or {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
		return
	}
	assert false
}

fn exec_cmd_args(a0 string, a1 string, a2 string, a3 string, a4 string, a5 string, a6 string, a7 string, a8 string, a9 string, count int) bool {
	mut args := []string{cap: count}
	defer {
		unsafe {
			(&array(&args)).free()
		}
	}
	args << a0
	args << a1
	args << a2
	args << a3
	args << a4
	args << a5
	args << a6
	args << a7
	args << a8
	if count == 10 {
		args << a9
	}
	res := os.exec(args)
	unsafe {
		res.output.free()
	}
	return res.exit_code == 0
}

fn try_compile_windows_dll(cc_name string, is_msvc bool, interop_dir string, c_path string, dll_path string, tmp_dir string) bool {
	cc_path := os.find_abs_path_of_executable(cc_name) or {
		errors.destroy_error(err)
		return false
	}
	mut inc_arg := ''
	mut fo_arg := ''
	mut fe_arg := ''
	mut imp_arg := ''
	defer {
		unsafe {
			inc_arg.free()
			fo_arg.free()
			fe_arg.free()
			imp_arg.free()
			cc_path.free()
		}
	}
	if is_msvc {
		inc_arg = '/I${interop_dir}'
		fo_arg = '/Fo:${tmp_dir}\\plugin.obj'
		fe_arg = '/Fe:${dll_path}'
		imp_arg = '/IMPLIB:${tmp_dir}\\plugin.lib'
		return exec_cmd_args(cc_path, '/nologo', '/LD', '/std:c11', inc_arg, fo_arg, c_path,
			fe_arg, '/link', imp_arg, 10)
	}
	inc_arg = '-I${interop_dir}'
	return exec_cmd_args(cc_path, '-shared', '-O2', '-Wall', '-Wextra', inc_arg, '-o',
		dll_path, c_path, '', 9)
}

fn test_real_c_shared_library_oracle_and_abi_probe() {
	$if linux || windows {
		c_src := '#include <stdint.h>
#include <stddef.h>
#include "codec_abi.h"

#if defined(_WIN32)
#define CODEC_TEST_EXPORT __declspec(dllexport)
#else
#define CODEC_TEST_EXPORT
#endif

#if defined(_MSC_VER) && !defined(__clang__) && (!defined(__STDC_VERSION__) || __STDC_VERSION__ < 201112L)
#define CODEC_TEST_ALIGNOF(T) __alignof(T)
#else
#define CODEC_TEST_ALIGNOF(T) _Alignof(T)
#endif

typedef struct GoldenStruct {
	uint8_t a;
	uint64_t b;
	int32_t c;
} GoldenStruct;

CODEC_TEST_EXPORT int32_t codec_test_probe(CodecAbiDescriptor* out) {
	if (!out) return -1;
	out->major = 1;
	out->minor = 2;
	out->patch = 3;
	out->reserved = 0;
	out->layout_hash = 0x5aff2e12674f079aULL;
	return 0;
}

CODEC_TEST_EXPORT int32_t codec_test_probe_bad_reserved(CodecAbiDescriptor* out) {
	if (!out) return -1;
	out->major = 1;
	out->minor = 2;
	out->patch = 3;
	out->reserved = 1;
	out->layout_hash = 0x5aff2e12674f079aULL;
	return 0;
}

CODEC_TEST_EXPORT int32_t codec_test_probe_failed(CodecAbiDescriptor* out) {
	(void)out;
	return -1;
}

CODEC_TEST_EXPORT void codec_test_layout_oracle(uint64_t* out_vals) {
	out_vals[0] = (uint64_t)sizeof(GoldenStruct);
	out_vals[1] = (uint64_t)CODEC_TEST_ALIGNOF(GoldenStruct);
	out_vals[2] = (uint64_t)offsetof(GoldenStruct, a);
	out_vals[3] = (uint64_t)offsetof(GoldenStruct, b);
	out_vals[4] = (uint64_t)offsetof(GoldenStruct, c);
	out_vals[5] = (uint64_t)sizeof(CodecAbiDescriptor);
	out_vals[6] = (uint64_t)sizeof(CodecAbiArg);
	out_vals[7] = (uint64_t)sizeof(CodecCBytesView);
}

CODEC_TEST_EXPORT int32_t codec_test_add(const CodecAbiArg* args, int32_t argc, CodecAbiArg* out, void* ctx) {
	(void)ctx;
	if (argc != 2 || !args || !out) return -1;
	if (args[0].tag != CODEC_ABI_TAG_I32 || args[1].tag != CODEC_ABI_TAG_I32 || args[0].reserved != 0 || args[1].reserved != 0) return -1;
	int32_t a = (int32_t)(uint32_t)args[0].bits;
	int32_t b = (int32_t)(uint32_t)args[1].bits;
	out->tag = CODEC_ABI_TAG_I32;
	out->reserved = 0;
	out->bits = (uint64_t)(uint32_t)(a + b);
	out->ptr = NULL;
	return 0;
}

static int32_t g_sentinel_calls = 0;
static int32_t g_free_calls = 0;

static int32_t codec_test_never_call(const CodecAbiArg* args, int32_t argc, CodecAbiArg* out, void* ctx) {
	(void)args;
	(void)argc;
	(void)out;
	(void)ctx;
	g_sentinel_calls++;
	return 99;
}

static void codec_test_free_cb(void* ptr, uint64_t len, void* ctx) {
	(void)ptr;
	(void)len;
	(void)ctx;
	g_free_calls++;
}

CODEC_TEST_EXPORT int32_t codec_test_header_guards(void) {
	CodecAbiDescriptor desc;
	CodecAbiArg out;
	CodecAbiArg arg;
	g_sentinel_calls = 0;
	g_free_calls = 0;
	arg.tag = CODEC_ABI_TAG_I32;
	arg.reserved = 0;
	arg.bits = 1;
	arg.ptr = NULL;
	if (codec_abi_invoke_probe(NULL, &desc) != -1) return 1;
	if (codec_abi_invoke_probe((void*)&desc, NULL) != -1) return 2;
	if (codec_abi_invoke_call(NULL, &arg, 1, &out, NULL) != -1) return 3;
	if (codec_abi_invoke_call(codec_test_never_call, &arg, -1, &out, NULL) != -1) return 4;
	if (codec_abi_invoke_call(codec_test_never_call, NULL, 1, &out, NULL) != -1) return 5;
	if (codec_abi_invoke_call(codec_test_never_call, &arg, 1, NULL, NULL) != -1) return 6;
	if (g_sentinel_calls != 0) return 7;
	codec_abi_invoke_free(NULL, NULL, 0, NULL);
	codec_abi_invoke_free(codec_test_free_cb, NULL, 0, NULL);
	if (g_free_calls != 1) return 8;
	return 0;
}
'
		interop_dir := os.dir(@FILE)
		defer {
			unsafe {
				interop_dir.free()
			}
		}

		mut tmp_dir := ''
		mut utf8_dir := ''
		mut c_path := ''
		mut lib_path := ''
		defer {
			unsafe {
				tmp_dir.free()
				utf8_dir.free()
				c_path.free()
				lib_path.free()
			}
		}

		$if windows {
			tmp_root := os.temp_dir()
			defer {
				unsafe {
					tmp_root.free()
				}
			}
			tmp_dir = os.join_path(tmp_root, 'codec_interop_test_${os.getpid()}')
			os.mkdir_all(tmp_dir) or {
				errors.destroy_error(err)
				assert false
				return
			}
			utf8_dir = os.join_path(tmp_dir, 'codéc_テスト_abi')
			os.mkdir_all(utf8_dir) or {
				errors.destroy_error(err)
				assert false
				return
			}
			c_path = os.join_path(tmp_dir, 'plugin.c')
			os.write_file(c_path, c_src) or {
				errors.destroy_error(err)
				assert false
				return
			}
			build_dll_path := os.join_path(tmp_dir, 'plugin.dll')
			defer {
				unsafe {
					build_dll_path.free()
				}
			}
			mut built := try_compile_windows_dll('gcc', false, interop_dir, c_path, build_dll_path,
				tmp_dir)
			if !built {
				built = try_compile_windows_dll('clang', false, interop_dir, c_path, build_dll_path,
					tmp_dir)
			}
			if !built {
				built = try_compile_windows_dll('cl', true, interop_dir, c_path, build_dll_path,
					tmp_dir)
			}
			assert built, 'no C compiler found on Windows to build DLL oracle'
			lib_path = os.join_path(utf8_dir, 'plugin.dll')
			os.cp(build_dll_path, lib_path) or {
				errors.destroy_error(err)
				assert false
				return
			}
			os.rm(build_dll_path) or {
				errors.destroy_error(err)
			}
		} $else {
			tmp_dir = '/tmp/codec_interop_test_${os.getpid()}'
			if unsafe { C.mkdir(&char(tmp_dir.str), 0o700) } != 0 {
				assert false
				return
			}
			utf8_dir = '${tmp_dir}/codéc_テスト_abi'
			if unsafe { C.mkdir(&char(utf8_dir.str), 0o700) } != 0 {
				unsafe {
					C.rmdir(&char(tmp_dir.str))
				}
				assert false
				return
			}
			c_path = '${tmp_dir}/plugin.c'
			lib_path = '${utf8_dir}/libplugin.so'
			fp := C.fopen(&char(c_path.str), c'wb')
			if fp == unsafe { nil } {
				unsafe {
					C.rmdir(&char(utf8_dir.str))
					C.rmdir(&char(tmp_dir.str))
				}
				assert false
				return
			}
			written := C.fwrite(c_src.str, u64(1), u64(c_src.len), fp)
			C.fclose(fp)
			if int(written) != c_src.len {
				unsafe {
					C.remove(&char(c_path.str))
					C.rmdir(&char(utf8_dir.str))
					C.rmdir(&char(tmp_dir.str))
				}
				assert false
				return
			}
			cmd := 'gcc -std=c11 -shared -fPIC -O2 -Wall -Wextra -Wpedantic -Wconversion -Wsign-conversion -Wshadow -Wstrict-prototypes -Wundef -Werror -I"${interop_dir}" "${c_path}" -o "${lib_path}"'
			defer {
				unsafe {
					cmd.free()
				}
			}
			if unsafe { C.system(&char(cmd.str)) } != 0 {
				unsafe {
					C.remove(&char(c_path.str))
					C.rmdir(&char(utf8_dir.str))
					C.rmdir(&char(tmp_dir.str))
				}
				assert false
				return
			}
		}
		defer {
			$if windows {
				os.rmdir_all(tmp_dir) or {
					errors.destroy_error(err)
				}
			} $else {
				unsafe {
					C.remove(&char(lib_path.str))
					C.remove(&char(c_path.str))
					C.rmdir(&char(utf8_dir.str))
					C.rmdir(&char(tmp_dir.str))
				}
			}
		}

		oracle_hash := u64(0x5aff2e12674f079a)
		expected_ok := new_abi_version(1, 0, 0, oracle_hash) or {
			errors.destroy_error(err)
			assert false
			return
		}
		mut h := load_native_trusted(lib_path, TrustBoundaryOptions{
			acknowledge_untrusted_code_not_isolated: true
			expected_abi:                            expected_ok
			require_abi_symbol:                      'codec_test_probe'
		}) or {
			errors.destroy_error(err)
			assert false
			return
		}
		defer {
			if h.is_open() {
				h.destroy()
			}
		}
		assert h.is_open()
		assert_linux_plugin_loaded(lib_path, true)

		// C layout oracle check
		oracle_sym := h.resolve_symbol('codec_test_layout_oracle') or {
			errors.destroy_error(err)
			h.destroy()
			assert false
			return
		}
		oracle_fn := LayoutOracleFn(oracle_sym)
		mut vals := []u64{len: 8}
		defer {
			unsafe {
				vals.free()
			}
		}
		oracle_fn(&u64(vals.data))
		assert vals[0] == 24
		assert vals[1] == 8
		assert vals[2] == 0
		assert vals[3] == 8
		assert vals[4] == 16
		assert vals[5] == 16
		assert vals[6] == 24
		assert vals[7] == 16

		// Real C ForeignCallFn via CallFrame
		add_sym := h.resolve_symbol('codec_test_add') or {
			errors.destroy_error(err)
			h.destroy()
			assert false
			return
		}
		c_add := ForeignCallFn(add_sym)
		mut cf := new_call_frame(2) or {
			errors.destroy_error(err)
			h.destroy()
			assert false
			return
		}
		defer {
			cf.destroy()
		}
		cf.push(arg_i32(17)) or {
			errors.destroy_error(err)
			h.destroy()
			assert false
			return
		}
		cf.push(arg_i32(25)) or {
			errors.destroy_error(err)
			h.destroy()
			assert false
			return
		}
		call_add_and_check(&cf, c_add, 42)

		// Verify C header inline null/negative-argc guards
		guards_sym := h.resolve_symbol('codec_test_header_guards') or {
			errors.destroy_error(err)
			h.destroy()
			assert false
			return
		}
		guards_fn := HeaderGuardsFn(guards_sym)
		assert guards_fn() == 0

		h.close() or {
			errors.destroy_error(err)
			assert false
			return
		}
		assert !h.is_open()
		assert_linux_plugin_loaded(lib_path, false)

		assert_native_load_error(lib_path, TrustBoundaryOptions{
			acknowledge_untrusted_code_not_isolated: true
			expected_abi:                            expected_ok
			require_abi_symbol:                      'codec_test_missing'
		}, err_symbol_not_found)
		assert_linux_plugin_loaded(lib_path, false)
		assert_native_load_error(lib_path, TrustBoundaryOptions{
			acknowledge_untrusted_code_not_isolated: true
			expected_abi:                            expected_ok
			require_abi_symbol:                      'codec_test_probe_failed'
		}, err_abi_incompatible)
		assert_linux_plugin_loaded(lib_path, false)

		// High-bit hash mismatch must fail closed and close handle cleanly
		expected_bad_hash := new_abi_version(1, 0, 0, oracle_hash ^ (u64(1) << 63)) or {
			errors.destroy_error(err)
			assert false
			return
		}
		mut bad_hash_err := false
		load_native_trusted(lib_path, TrustBoundaryOptions{
			acknowledge_untrusted_code_not_isolated: true
			expected_abi:                            expected_bad_hash
			require_abi_symbol:                      'codec_test_probe'
		}) or {
			assert errors.code_of(err) == err_abi_incompatible
			errors.destroy_error(err)
			bad_hash_err = true
			ForeignHandle{}
		}
		assert bad_hash_err
		assert_linux_plugin_loaded(lib_path, false)

		// Non-zero reserved field in probe must fail closed and unload handle
		mut bad_res_err := false
		load_native_trusted(lib_path, TrustBoundaryOptions{
			acknowledge_untrusted_code_not_isolated: true
			expected_abi:                            expected_ok
			require_abi_symbol:                      'codec_test_probe_bad_reserved'
		}) or {
			assert errors.code_of(err) == err_abi_incompatible
			errors.destroy_error(err)
			bad_res_err = true
			ForeignHandle{}
		}
		assert bad_res_err

		// Verify the DLL/SO file can be unlinked after close + failed ABI probes
		// (on Windows, any leaked HMODULE keeps the file locked and fails os.rm!)
		$if windows {
			os.rm(lib_path) or {
				errors.destroy_error(err)
				assert false, 'failed to delete loaded DLL after close/probes (leaked HMODULE?)'
				return
			}
		}
	}
}

fn test_abi_arg_checked_extractor_rejections() {
	// Wrong tag: as_i32 on arg_u64
	u64_arg := arg_u64(42)
	if _ := u64_arg.as_i32() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}

	// reserved != 0 on scalar and bytes
	bad_res := AbiArg{
		tag:      u32(AbiTag.i32_t)
		reserved: 1
		bits:     7
	}
	if _ := bad_res.as_i32() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	bad_res_bytes := AbiArg{
		tag:      u32(AbiTag.bytes_t)
		reserved: 1
		bits:     0
	}
	if _ := bad_res_bytes.as_bytes(64) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}

	// Non-null ptr on a scalar AbiArg
	dummy := u8(1)
	bad_ptr := AbiArg{
		tag:  u32(AbiTag.i64_t)
		bits: 99
		ptr:  &dummy
	}
	if _ := bad_ptr.as_i64() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}

	// Non-zero upper 32 bits in bits on i32, u32, and f32
	hi_i32 := AbiArg{
		tag:  u32(AbiTag.i32_t)
		bits: u64(0x1_0000_0001)
	}
	if _ := hi_i32.as_i32() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}

	hi_u32 := AbiArg{
		tag:  u32(AbiTag.u32_t)
		bits: u64(0x1_0000_0002)
	}
	if _ := hi_u32.as_u32() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}

	hi_f32 := AbiArg{
		tag:  u32(AbiTag.f32_t)
		bits: u64(0x1_3f80_0000)
	}
	if _ := hi_f32.as_f32() {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
}

fn foreign_return_bad_bytes(args &AbiArg, argc i32, out &AbiArg, ctx voidptr) i32 {
	_ = args
	_ = argc
	_ = ctx
	unsafe {
		*out = AbiArg{
			tag:  u32(AbiTag.bytes_t)
			bits: 64
			ptr:  nil
		}
	}
	return 0
}

fn foreign_return_bad_scalar_ptr(args &AbiArg, argc i32, out &AbiArg, ctx voidptr) i32 {
	_ = args
	_ = argc
	unsafe {
		*out = AbiArg{
			tag:  u32(AbiTag.i32_t)
			bits: 7
			ptr:  &u8(ctx)
		}
	}
	return 0
}

fn foreign_return_bad_i32_high_bits(args &AbiArg, argc i32, out &AbiArg, ctx voidptr) i32 {
	_ = args
	_ = argc
	_ = ctx
	unsafe {
		*out = AbiArg{
			tag:  u32(AbiTag.i32_t)
			bits: u64(0xffffffffffffffff)
			ptr:  nil
		}
	}
	return 0
}

fn foreign_return_bad_f32_high_bits(args &AbiArg, argc i32, out &AbiArg, ctx voidptr) i32 {
	_ = args
	_ = argc
	_ = ctx
	unsafe {
		*out = AbiArg{
			tag:  u32(AbiTag.f32_t)
			bits: u64(0x1_3f80_0000)
			ptr:  nil
		}
	}
	return 0
}

fn test_interop_overlap_and_call_frame_abi_boundaries() {
	// Overlapping src/dst in to_c_nul_terminated_into must not trigger memcpy-param-overlap UB.
	mut overlap_buf := [u8(`x`), `a`, `b`, `c`, `y`, `z`]
	defer {
		unsafe {
			overlap_buf.free()
		}
	}
	overlap_src := unsafe { (&u8(overlap_buf.data) + 1).vbytes(3) }
	wrote := to_c_nul_terminated_into(overlap_src, mut overlap_buf) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert wrote == 4
	assert overlap_buf[0] == `a` && overlap_buf[1] == `b` && overlap_buf[2] == `c`
		&& overlap_buf[3] == 0

	// Overlapping dst in ForeignBuffer.copy_into must not trigger memcpy-param-overlap UB.
	mut rec := FreeRecord{}
	mut fb_buf := [u8(`1`), `2`, `3`, `4`, `5`]
	defer {
		unsafe {
			fb_buf.free()
		}
	}
	mut fb := adopt_foreign_buffer(unsafe { &u8(fb_buf.data) + 1 }, 3, mock_free_callback,
		&rec, 64) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		fb.destroy()
	}
	copied := fb.copy_into(mut fb_buf) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert copied == 3 && fb_buf[0] == `2` && fb_buf[1] == `3` && fb_buf[2] == `4`

	// new_call_frame must reject max_args > max_i32 before allocating or truncating argc.
	if sizeof(int) > 4 {
		over_i32 := int(u64(2147483648))
		assert over_i32 > 0
		if mut bad_cf := new_call_frame(over_i32) {
			bad_cf.destroy()
			assert false
		} else {
			assert errors.code_of(err) == err_invalid_policy
			errors.destroy_error(err)
		}
	}

	// CallFrame.push must reject malformed AbiArg layout invariants atomically.
	mut cf := new_call_frame(4) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		cf.destroy()
	}
	if _ := cf.push(AbiArg{
		tag:  u32(AbiTag.bytes_t)
		bits: 16
		ptr:  unsafe { nil }
	})
	{
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	mut marker := u8(9)
	if _ := cf.push(AbiArg{
		tag:  u32(AbiTag.i32_t)
		bits: 5
		ptr:  &marker
	})
	{
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	if _ := cf.push(AbiArg{
		tag:  u32(AbiTag.u32_t)
		bits: u64(0x1_0000_0001)
		ptr:  unsafe { nil }
	})
	{
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_policy
		errors.destroy_error(err)
	}
	assert cf.len() == 0

	// CallFrame.call must reject malformed AbiArg outputs returned by foreign code.
	if _ := cf.call(foreign_return_bad_bytes, unsafe { nil }) {
		assert false
	} else {
		assert errors.code_of(err) == err_foreign_call_failed
		errors.destroy_error(err)
	}
	if _ := cf.call(foreign_return_bad_scalar_ptr, &marker) {
		assert false
	} else {
		assert errors.code_of(err) == err_foreign_call_failed
		errors.destroy_error(err)
	}
	if _ := cf.call(foreign_return_bad_i32_high_bits, unsafe { nil }) {
		assert false
	} else {
		assert errors.code_of(err) == err_foreign_call_failed
		errors.destroy_error(err)
	}
	if _ := cf.call(foreign_return_bad_f32_high_bits, unsafe { nil }) {
		assert false
	} else {
		assert errors.code_of(err) == err_foreign_call_failed
		errors.destroy_error(err)
	}
}
