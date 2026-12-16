/*
 * radoxv/codec — Normative C ABI Header (v1)
 *
 * Fixed-width, compiler-independent C ABI structs and function signatures for
 * C / Python ctypes / JS FFI / WASM / dynamic library interop.
 *
 * Invariants:
 * - Zero V runtime types (no V string, []T, map, closure, or V sum type).
 * - Explicit (ptr, len) spans using uint64_t; never rely on NUL termination
 *   for binary spans.
 * - Zero unwinding across ABI boundaries; all errors return negative int32_t
 *   status codes matching codec.interop.AbiStatus.
 * - Dynamic loading helpers avoid V vlib/dl Unix error-string leaks and
 *   Windows to_wide() leaks under -gc none.
 */

#ifndef RADOXV_CODEC_ABI_H
#define RADOXV_CODEC_ABI_H

#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#include <windows.h>
#else
#include <dlfcn.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* Tag values for CodecAbiArg.tag (explicit fixed-width discriminant). */
#define CODEC_ABI_TAG_UNSET  0u
#define CODEC_ABI_TAG_I32    1u
#define CODEC_ABI_TAG_I64    2u
#define CODEC_ABI_TAG_U32    3u
#define CODEC_ABI_TAG_U64    4u
#define CODEC_ABI_TAG_F32    5u
#define CODEC_ABI_TAG_F64    6u
#define CODEC_ABI_TAG_BYTES  7u

/* Explicit 16-byte ABI negotiation descriptor (LP64 / LLP64 / ILP32). */
typedef struct CodecAbiDescriptor {
	uint16_t major;
	uint16_t minor;
	uint16_t patch;
	uint16_t reserved; /* must be 0 */
	uint64_t layout_hash;
} CodecAbiDescriptor;

/* ABI probe entry-point signature exported by trusted native plugins.
 * Must fill *out and return 0 on success, or a negative AbiStatus on failure. */
typedef int32_t (*CodecAbiProbeFn)(CodecAbiDescriptor* out);

/* Explicit non-owning byte span across C ABI boundaries. */
typedef struct CodecCBytesView {
	const uint8_t* ptr;
	uint64_t len;
} CodecCBytesView;

/* Fixed-layout C ABI argument / return value (24 bytes on 64-bit targets).
 * Scalar values store their exact bit pattern in `bits` (zero-extended for 32-bit
 * values) with `ptr == NULL`. Bytes values store `tag = CODEC_ABI_TAG_BYTES`,
 * `bits = byte_len`, and `ptr = data_ptr`. */
typedef struct CodecAbiArg {
	uint32_t tag;
	uint32_t reserved; /* must be 0 */
	uint64_t bits;
	const uint8_t* ptr;
} CodecAbiArg;

/* Zero-unwind C ABI callable signature. Returns 0 on success or negative AbiStatus. */
typedef int32_t (*CodecForeignCallFn)(
	const CodecAbiArg* args,
	int32_t argc,
	CodecAbiArg* out,
	void* ctx
);

/* Matching foreign allocator destructor callback. */
typedef void (*CodecForeignFreeFn)(void* ptr, uint64_t len, void* ctx);

/* Invoke a resolved ABI probe pointer without V interface/sum-type marshalling.
 * Relies on POSIX dlsym / Win32 GetProcAddress flat code/data pointer representation
 * (guarded by sizeof check and memcpy to satisfy ISO C11 -Wpedantic). */
static inline int32_t codec_abi_invoke_probe(void* sym, CodecAbiDescriptor* out) {
	if (sym == NULL || out == NULL) {
		return -1;
	}
	CodecAbiProbeFn fn = NULL;
	if (sizeof(fn) != sizeof(sym)) {
		return -1;
	}
	memcpy(&fn, &sym, sizeof(fn));
	return fn(out);
}

/* Invoke a foreign C ABI callback directly. */
static inline int32_t codec_abi_invoke_call(
	CodecForeignCallFn fn,
	const CodecAbiArg* args,
	int32_t argc,
	CodecAbiArg* out,
	void* ctx
) {
	if (fn == NULL || out == NULL || argc < 0) {
		return -1;
	}
	if (argc > 0 && args == NULL) {
		return -1;
	}
	return fn(args, argc, out, ctx);
}

/* Invoke a foreign allocator free callback directly. */
static inline void codec_abi_invoke_free(
	CodecForeignFreeFn fn,
	void* ptr,
	uint64_t len,
	void* ctx
) {
	if (fn != NULL) {
		fn(ptr, len, ctx);
	}
}

/* Audited, zero-leak dynamic library open (NUL-terminated UTF-8 path).
 * Returns handle on success or NULL on failure. */
static inline void* codec_abi_dl_open(const char* path_utf8) {
	if (path_utf8 == NULL || path_utf8[0] == '\0') {
		return NULL;
	}
#if defined(_WIN32)
	int wlen = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path_utf8, -1, NULL, 0);
	if (wlen <= 0 || wlen > 32768) {
		return NULL;
	}
	wchar_t* wbuf = (wchar_t*)malloc((size_t)wlen * sizeof(wchar_t));
	if (wbuf == NULL) {
		return NULL;
	}
	int written = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path_utf8, -1, wbuf, wlen);
	if (written <= 0) {
		free(wbuf);
		return NULL;
	}
	HMODULE h = LoadLibraryW(wbuf);
	free(wbuf);
	return (void*)h;
#else
	return dlopen(path_utf8, RTLD_NOW | RTLD_LOCAL);
#endif
}

/* Resolve an exported C symbol by NUL-terminated ASCII name.
 * On Win32, uses sizeof-guarded memcpy from FARPROC to void* per flat Win32 ABI. */
static inline void* codec_abi_dl_sym(void* handle, const char* sym_name) {
	if (handle == NULL || sym_name == NULL || sym_name[0] == '\0') {
		return NULL;
	}
#if defined(_WIN32)
	FARPROC proc = GetProcAddress((HMODULE)handle, sym_name);
	void* sym = NULL;
	if (proc == NULL || sizeof(sym) != sizeof(proc)) {
		return NULL;
	}
	memcpy(&sym, &proc, sizeof(sym));
	return sym;
#else
	return dlsym(handle, sym_name);
#endif
}

/* Close a dynamic library handle. Returns 0 on success, -1 on OS failure. */
static inline int32_t codec_abi_dl_close(void* handle) {
	if (handle == NULL) {
		return -1;
	}
#if defined(_WIN32)
	return FreeLibrary((HMODULE)handle) != 0 ? 0 : -1;
#else
	return dlclose(handle) == 0 ? 0 : -1;
#endif
}

#ifdef __cplusplus
}
#endif

#endif /* RADOXV_CODEC_ABI_H */
