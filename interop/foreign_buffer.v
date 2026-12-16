module interop

import base.errors

// ForeignFreeFn is the matching-allocator destructor callback for ForeignBuffer.
// Matches CodecForeignFreeFn in codec_abi.h.
pub type ForeignFreeFn = fn (ptr voidptr, len u64, ctx voidptr)

// ForeignBuffer owns a foreign-allocated byte buffer paired with its matching
// ForeignFreeFn destructor. Single owner; call close() or destroy() idempotently.
pub struct ForeignBuffer {
mut:
	ptr      voidptr
	byte_len u64
	free_fn  ForeignFreeFn = unsafe { nil }
	ctx      voidptr
	closed   bool
	valid    bool
}

// adopt_foreign_buffer adopts a foreign allocation with its matching free_fn.
// Failed adoption never invokes free_fn. Zero-length buffers are accepted and
// still invoke free_fn(ptr, 0, ctx) once on close().
pub fn adopt_foreign_buffer(ptr voidptr, len u64, free_fn ForeignFreeFn, ctx voidptr, max_bytes u64) !ForeignBuffer {
	if voidptr(free_fn) == unsafe { nil } {
		return errors.new_literal(err_missing_free_fn, .invalid_input, 'foreign buffer requires non-nil free_fn')
	}
	if ptr == unsafe { nil } && len > 0 {
		return errors.new_literal(err_invalid_buffer, .invalid_input, 'non-empty foreign buffer cannot have nil ptr')
	}
	if len > max_bytes || len > u64(max_int) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'foreign buffer length exceeds limit')
	}
	return ForeignBuffer{
		ptr:      ptr
		byte_len: len
		free_fn:  free_fn
		ctx:      ctx
		closed:   false
		valid:    true
	}
}

// len returns the buffer byte length while open (0 if closed or uninitialized).
pub fn (b &ForeignBuffer) len() u64 {
	return if b.valid && !b.closed { b.byte_len } else { 0 }
}

// is_closed reports whether b has been closed or is uninitialized.
pub fn (b &ForeignBuffer) is_closed() bool {
	return b.closed || !b.valid
}

// as_slice returns a non-owning borrowed []u8 view valid until close().
pub fn (b &ForeignBuffer) as_slice() ![]u8 {
	if b.closed {
		return errors.new_literal(err_closed, .closed, 'foreign buffer is closed')
	}
	if !b.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized foreign buffer')
	}
	if b.byte_len == 0 {
		return []u8{}
	}
	return unsafe { (&u8(b.ptr)).vbytes(int(b.byte_len)) }
}

// copy_into copies the foreign buffer contents into dst, returning bytes copied.
pub fn (b &ForeignBuffer) copy_into(mut dst []u8) !int {
	if b.closed {
		return errors.new_literal(err_closed, .closed, 'foreign buffer is closed')
	}
	if !b.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized foreign buffer')
	}
	if b.byte_len > u64(dst.len) {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small')
	}
	if b.byte_len == 0 {
		return 0
	}
	unsafe {
		vmemmove(dst.data, b.ptr, int(b.byte_len))
	}
	return int(b.byte_len)
}

// close invokes free_fn(ptr, len, ctx) exactly once across N >= 1 calls.
pub fn (mut b ForeignBuffer) close() {
	if !b.valid || b.closed {
		return
	}
	f := b.free_fn
	p := b.ptr
	l := b.byte_len
	c := b.ctx
	b.ptr = unsafe { nil }
	b.byte_len = 0
	b.free_fn = unsafe { nil }
	b.ctx = unsafe { nil }
	b.closed = true
	b.valid = false
	if voidptr(f) != unsafe { nil } {
		f(p, l, c)
	}
}

// destroy is an idempotent alias for close() for defer symmetry.
pub fn (mut b ForeignBuffer) destroy() {
	b.close()
}
