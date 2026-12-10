// Module interop provides explicit C ABI boundaries, deterministic ABI version and
// struct-layout negotiation, matching-allocator ForeignBuffer, trust-acknowledged
// dynamic library loading (ForeignHandle), and zero-unwind C/Python/JS/WASM marshalling.
module interop

#flag linux -ldl
#include "@DIR/codec_abi.h"

@[typedef]
struct C.CodecAbiDescriptor {
mut:
	major       u16
	minor       u16
	patch       u16
	reserved    u16
	layout_hash u64
}

@[typedef]
struct C.CodecCBytesView {
mut:
	ptr &u8
	len u64
}

@[typedef]
struct C.CodecAbiArg {
mut:
	tag      u32
	reserved u32
	bits     u64
	ptr      &u8
}

fn C.codec_abi_invoke_probe(sym voidptr, out &C.CodecAbiDescriptor) i32
fn C.codec_abi_dl_open(path_utf8 &char) voidptr
fn C.codec_abi_dl_sym(handle voidptr, sym_name &char) voidptr
fn C.codec_abi_dl_close(handle voidptr) i32

// Stable error codes for module codec.interop (30600..30699).
pub const err_invalid_policy = 30601
pub const err_uninitialized = 30602
pub const err_abi_incompatible = 30603
pub const err_layout_unsupported = 30604
pub const err_invalid_buffer = 30605
pub const err_missing_free_fn = 30606
pub const err_closed = 30607
pub const err_trust_not_acked = 30608
pub const err_load_failed = 30609
pub const err_symbol_not_found = 30610
pub const err_interior_nul = 30611
pub const err_buffer_too_small = 30612
pub const err_limit_exceeded = 30613
pub const err_out_of_bounds = 30614
pub const err_foreign_call_failed = 30615
