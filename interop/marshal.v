module interop

import base.errors

// CBytesView is a non-owning explicit (ptr, len) byte span across C ABI boundaries.
// Matches CodecCBytesView in codec_abi.h.
pub struct CBytesView {
pub:
	ptr &u8 = unsafe { nil }
	len u64
}

// from_c_bytes copies a C (ptr, len) byte span into an owned V []u8 after bounds validation.
pub fn from_c_bytes(ptr &u8, len u64, max_bytes u64) ![]u8 {
	if ptr == unsafe { nil } && len > 0 {
		return errors.new_literal(err_invalid_buffer, .invalid_input, 'non-empty C bytes view has nil ptr')
	}
	if len > max_bytes || len > u64(max_int) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'C bytes length exceeds limit')
	}
	if len == 0 {
		return []u8{}
	}
	mut out := []u8{len: int(len)}
	unsafe {
		vmemcpy(out.data, ptr, int(len))
	}
	return out
}

// to_c_nul_terminated_into copies src into dst followed by a trailing NUL byte.
// Error-atomic: rejects interior NUL (err_interior_nul) or small dst (err_buffer_too_small)
// without modifying dst. Returns total bytes written including NUL.
pub fn to_c_nul_terminated_into(src []u8, mut dst []u8) !int {
	for b in src {
		if b == 0 {
			return errors.new_literal(err_interior_nul, .invalid_input, 'source bytes contain interior NUL')
		}
	}
	if src.len >= dst.len {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for NUL terminator')
	}
	if src.len > 0 {
		unsafe {
			vmemmove(dst.data, src.data, src.len)
		}
	}
	dst[src.len] = 0
	return src.len + 1
}

// AbiStatus represents zero-unwind C ABI status codes (0 on success, negative on error).
pub enum AbiStatus {
	ok             = 0
	invalid_input  = -1
	not_found      = -2
	closed         = -3
	conflict       = -4
	unavailable    = -5
	limit_exceeded = -6
	unsupported    = -7
	corrupt        = -8
	internal       = -9
	canceled       = -10
	timeout        = -11
	unknown        = -12
}

// status_from_error maps any base.errors IError deterministically to an AbiStatus.
pub fn status_from_error(err IError) AbiStatus {
	return match errors.category_of(err) {
		.invalid_input { .invalid_input }
		.not_found { .not_found }
		.closed { .closed }
		.conflict { .conflict }
		.unavailable { .unavailable }
		.limit_exceeded { .limit_exceeded }
		.unsupported { .unsupported }
		.corrupt { .corrupt }
		.internal { .internal }
		.canceled { .canceled }
		.timeout { .timeout }
		.unknown { .unknown }
	}
}

// status_from_i32 maps a raw C i32 status code to AbiStatus.
// Positive codes map to .internal; unrecognized negative codes map to .unknown.
pub fn status_from_i32(raw i32) AbiStatus {
	return match raw {
		0 { .ok }
		-1 { .invalid_input }
		-2 { .not_found }
		-3 { .closed }
		-4 { .conflict }
		-5 { .unavailable }
		-6 { .limit_exceeded }
		-7 { .unsupported }
		-8 { .corrupt }
		-9 { .internal }
		-10 { .canceled }
		-11 { .timeout }
		-12 { .unknown }
		else {
			if raw > 0 { .internal } else { .unknown }
		}
	}
}

// error_from_status converts a non-ok AbiStatus into a static-literal IError.
pub fn error_from_status(st AbiStatus) ! {
	match st {
		.ok {
			return
		}
		.invalid_input {
			return errors.new_literal(err_invalid_policy, .invalid_input, 'abi invalid input')
		}
		.not_found {
			return errors.new_literal(err_symbol_not_found, .not_found, 'abi not found')
		}
		.closed {
			return errors.new_literal(err_closed, .closed, 'abi closed')
		}
		.conflict {
			return errors.new_literal(err_abi_incompatible, .conflict, 'abi conflict')
		}
		.unavailable {
			return errors.new_literal(err_load_failed, .unavailable, 'abi unavailable')
		}
		.limit_exceeded {
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'abi limit exceeded')
		}
		.unsupported {
			return errors.new_literal(err_layout_unsupported, .unsupported, 'abi unsupported')
		}
		.corrupt {
			return errors.new_literal(err_foreign_call_failed, .corrupt, 'abi corrupt')
		}
		.internal {
			return errors.new_literal(err_foreign_call_failed, .internal, 'abi internal error')
		}
		.canceled {
			return errors.new_literal(err_foreign_call_failed, .canceled, 'abi canceled')
		}
		.timeout {
			return errors.new_literal(err_foreign_call_failed, .timeout, 'abi timeout')
		}
		.unknown {
			return errors.new_literal(err_foreign_call_failed, .unknown, 'abi unknown error')
		}
	}
}

// AbiTag identifies the active variant in a flat C ABI AbiArg.
pub enum AbiTag {
	unset   = 0
	i32_t   = 1
	i64_t   = 2
	u32_t   = 3
	u64_t   = 4
	f32_t   = 5
	f64_t   = 6
	bytes_t = 7
}

// AbiArg is a flat 24-byte C-layout argument/return value matching CodecAbiArg.
pub struct AbiArg {
pub:
	tag      u32
	reserved u32
	bits     u64
	ptr      &u8 = unsafe { nil }
}

// arg_i32 constructs an i32 AbiArg.
pub fn arg_i32(v i32) AbiArg {
	return AbiArg{
		tag:  u32(AbiTag.i32_t)
		bits: u64(u32(v))
	}
}

// arg_i64 constructs an i64 AbiArg.
pub fn arg_i64(v i64) AbiArg {
	return AbiArg{
		tag:  u32(AbiTag.i64_t)
		bits: u64(v)
	}
}

// arg_u32 constructs a u32 AbiArg.
pub fn arg_u32(v u32) AbiArg {
	return AbiArg{
		tag:  u32(AbiTag.u32_t)
		bits: u64(v)
	}
}

// arg_u64 constructs a u64 AbiArg.
pub fn arg_u64(v u64) AbiArg {
	return AbiArg{
		tag:  u32(AbiTag.u64_t)
		bits: v
	}
}

// arg_f32 constructs an f32 AbiArg preserving exact IEEE-754 bit pattern.
pub fn arg_f32(v f32) AbiArg {
	mut raw := u32(0)
	unsafe {
		vmemcpy(&raw, &v, 4)
	}
	return AbiArg{
		tag:  u32(AbiTag.f32_t)
		bits: u64(raw)
	}
}

// arg_f64 constructs an f64 AbiArg preserving exact IEEE-754 bit pattern.
pub fn arg_f64(v f64) AbiArg {
	mut raw := u64(0)
	unsafe {
		vmemcpy(&raw, &v, 8)
	}
	return AbiArg{
		tag:  u32(AbiTag.f64_t)
		bits: raw
	}
}

// arg_bytes constructs a non-owning bytes AbiArg from a CBytesView.
pub fn arg_bytes(view CBytesView) AbiArg {
	return AbiArg{
		tag:  u32(AbiTag.bytes_t)
		bits: view.len
		ptr:  view.ptr
	}
}

fn (a AbiArg) check_scalar(expected AbiTag) ! {
	if a.reserved != 0 || a.tag != u32(expected) || a.ptr != unsafe { nil } {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'abi arg tag or layout mismatch')
	}
}

// as_i32 extracts an i32 after checking tag and layout invariants.
pub fn (a AbiArg) as_i32() !i32 {
	a.check_scalar(.i32_t)!
	if a.bits > u64(0xffffffff) {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'abi i32 bits out of range')
	}
	return i32(u32(a.bits))
}

// as_i64 extracts an i64 after checking tag and layout invariants.
pub fn (a AbiArg) as_i64() !i64 {
	a.check_scalar(.i64_t)!
	return i64(a.bits)
}

// as_u32 extracts a u32 after checking tag and layout invariants.
pub fn (a AbiArg) as_u32() !u32 {
	a.check_scalar(.u32_t)!
	if a.bits > u64(0xffffffff) {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'abi u32 bits out of range')
	}
	return u32(a.bits)
}

// as_u64 extracts a u64 after checking tag and layout invariants.
pub fn (a AbiArg) as_u64() !u64 {
	a.check_scalar(.u64_t)!
	return a.bits
}

// as_f32 extracts an f32 after checking tag and layout invariants.
pub fn (a AbiArg) as_f32() !f32 {
	a.check_scalar(.f32_t)!
	if a.bits > u64(0xffffffff) {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'abi f32 bits out of range')
	}
	raw := u32(a.bits)
	mut out := f32(0)
	unsafe {
		vmemcpy(&out, &raw, 4)
	}
	return out
}

// as_f64 extracts an f64 after checking tag and layout invariants.
pub fn (a AbiArg) as_f64() !f64 {
	a.check_scalar(.f64_t)!
	raw := a.bits
	mut out := f64(0)
	unsafe {
		vmemcpy(&out, &raw, 8)
	}
	return out
}

// as_bytes copies a bytes AbiArg into an owned []u8 bounded by max_bytes.
pub fn (a AbiArg) as_bytes(max_bytes u64) ![]u8 {
	if a.reserved != 0 || a.tag != u32(AbiTag.bytes_t) {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'abi arg is not bytes')
	}
	return from_c_bytes(a.ptr, a.bits, max_bytes)
}

// ForeignCallFn is the zero-unwind C ABI callable signature matching CodecForeignCallFn.
pub type ForeignCallFn = fn (args &AbiArg, argc i32, out &AbiArg, ctx voidptr) i32

// CallFrame holds a bounded pre-allocated argument array for zero-unwind C ABI calls.
// Single owner; call destroy() idempotently under -gc none.
pub struct CallFrame {
mut:
	args     []AbiArg
	max_args int
	valid    bool
}

fn is_valid_abi_arg(val AbiArg) bool {
	if val.reserved != 0 || val.tag == u32(AbiTag.unset) || val.tag > u32(AbiTag.bytes_t) {
		return false
	}
	if val.tag == u32(AbiTag.bytes_t) {
		return val.bits == 0 || val.ptr != unsafe { nil }
	}
	if val.ptr != unsafe { nil } {
		return false
	}
	if val.tag == u32(AbiTag.i32_t) || val.tag == u32(AbiTag.u32_t)
		|| val.tag == u32(AbiTag.f32_t) {
		return val.bits <= u64(0xffffffff)
	}
	return true
}

// new_call_frame allocates a CallFrame with capacity max_args (1..max_i32).
pub fn new_call_frame(max_args int) !CallFrame {
	if max_args <= 0 || u64(max_args) > u64(2147483647) {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'max_args must be in 1..max_i32')
	}
	return CallFrame{
		args:     []AbiArg{cap: max_args}
		max_args: max_args
		valid:    true
	}
}

// push appends val to the call frame atomically, rejecting invalid tags/layout or overflow.
pub fn (mut f CallFrame) push(val AbiArg) ! {
	if !f.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized call frame')
	}
	if !is_valid_abi_arg(val) {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'invalid abi arg')
	}
	if f.args.len >= f.max_args {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'call frame argument limit exceeded')
	}
	f.args << val
}

// reset clears all pushed arguments while retaining allocated capacity.
pub fn (mut f CallFrame) reset() {
	if f.valid {
		f.args.clear()
	}
}

// len returns the current argument count in the frame.
pub fn (f &CallFrame) len() int {
	return if f.valid { f.args.len } else { 0 }
}

// call invokes func with the frame's arguments, returning the validated output AbiArg.
// Callers must keep any CBytesView backing memory and owning ForeignHandle alive during call().
pub fn (f &CallFrame) call(func ForeignCallFn, ctx voidptr) !AbiArg {
	if !f.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized call frame')
	}
	if voidptr(func) == unsafe { nil } {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'foreign call function must not be nil')
	}
	mut out := AbiArg{}
	args_ptr := if f.args.len > 0 { unsafe { &f.args[0] } } else { unsafe { &AbiArg(nil) } }
	raw_st := func(args_ptr, i32(f.args.len), &out, ctx)
	if raw_st != 0 {
		error_from_status(status_from_i32(raw_st))!
	}
	if !is_valid_abi_arg(out) {
		return errors.new_literal(err_foreign_call_failed, .internal, 'foreign call returned invalid AbiArg')
	}
	return out
}

// destroy releases the call frame buffer idempotently under -gc none.
pub fn (mut f CallFrame) destroy() {
	if f.args.cap > 0 {
		unsafe {
			f.args.free()
		}
	}
	f.max_args = 0
	f.valid = false
}
