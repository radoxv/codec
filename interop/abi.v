module interop

import base.errors
import codec.schema
import memory.layout

const fnv1a_64_offset_basis = u64(0xcbf29ce484222325)
const fnv1a_64_prime = u64(0x100000001b3)
const c_abi_hash_domain = 'radoxv.codec.cabi.v1'

// AbiVersion identifies a C ABI version and 64-bit structural layout hash.
// Maps 1:1 to C.CodecAbiDescriptor (16 bytes with reserved == 0).
pub struct AbiVersion {
pub:
	major       u16
	minor       u16
	patch       u16
	layout_hash u64
}

// new_abi_version constructs a validated AbiVersion, rejecting major == 0.
pub fn new_abi_version(major u16, minor u16, patch u16, layout_hash u64) !AbiVersion {
	if major == 0 {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'abi major version must be > 0')
	}
	return AbiVersion{
		major:       major
		minor:       minor
		patch:       patch
		layout_hash: layout_hash
	}
}

// compatible reports whether provider satisfies consumer's ABI requirements.
pub fn (provider AbiVersion) compatible(consumer AbiVersion) bool {
	return provider.major != 0 && provider.major == consumer.major
		&& provider.layout_hash == consumer.layout_hash && provider.minor >= consumer.minor
}

// check_compatible verifies provider satisfies consumer, returning err_abi_incompatible on mismatch.
pub fn (provider AbiVersion) check_compatible(consumer AbiVersion) ! {
	if !provider.compatible(consumer) {
		return errors.new_literal(err_abi_incompatible, .conflict, 'abi version incompatible')
	}
}

// CAbiLayout holds the verified LP64/LLP64 C struct layout and normative FNV-1a hash
// derived from a scalar codec.schema.Schema.
// Single owner; call destroy() idempotently under -gc none.
pub struct CAbiLayout {
mut:
	lay   layout.Layout
	hash  u64
	valid bool
}

@[inline]
fn fnv1a_u8(h u64, b u8) u64 {
	return (h ^ u64(b)) * fnv1a_64_prime
}

@[inline]
fn fnv1a_u32_be(h_in u64, v u32) u64 {
	mut h := fnv1a_u8(h_in, u8(v >> 24))
	h = fnv1a_u8(h, u8(v >> 16))
	h = fnv1a_u8(h, u8(v >> 8))
	return fnv1a_u8(h, u8(v))
}

@[inline]
fn fnv1a_u64_be(h_in u64, v u64) u64 {
	mut h := fnv1a_u8(h_in, u8(v >> 56))
	h = fnv1a_u8(h, u8(v >> 48))
	h = fnv1a_u8(h, u8(v >> 40))
	h = fnv1a_u8(h, u8(v >> 32))
	h = fnv1a_u8(h, u8(v >> 24))
	h = fnv1a_u8(h, u8(v >> 16))
	h = fnv1a_u8(h, u8(v >> 8))
	return fnv1a_u8(h, u8(v))
}

fn c_scalar_size_align(kind schema.FieldKind) !(u64, u64) {
	return match kind {
		.bool_t, .i8_t, .u8_t {
			u64(1), u64(1)
		}
		.i16_t, .u16_t {
			u64(2), u64(2)
		}
		.i32_t, .u32_t, .f32_t {
			u64(4), u64(4)
		}
		.i64_t, .u64_t, .f64_t {
			u64(8), u64(8)
		}
		else {
			errors.new_literal(err_layout_unsupported, .unsupported, 'field kind not supported in C ABI layout')
		}
	}
}

// c_abi_layout computes the LP64/LLP64 C struct layout and normative 64-bit FNV-1a
// layout_hash for a scalar Schema in canonical ascending field.id order.
pub fn c_abi_layout(s &schema.Schema) !CAbiLayout {
	if s == unsafe { nil } || !s.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized schema')
	}
	count := s.field_count()
	if count == 0 {
		return errors.new_literal(err_layout_unsupported, .unsupported, 'empty schema has no C ABI layout')
	}
	mut specs := []layout.FieldSpec{cap: count}
	defer {
		if specs.cap > 0 {
			unsafe {
				specs.free()
			}
		}
	}
	for i in 0 .. count {
		fv := s.field_at(i) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			return errors.new_literal(err_uninitialized, .invalid_input, 'failed to read schema field')
		}
		sz, al := c_scalar_size_align(fv.kind)!
		specs << layout.FieldSpec{
			size:  sz
			align: al
		}
	}
	mut lay := layout.compute_layout(specs) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return errors.new_literal(err_layout_unsupported, .unsupported, 'failed to compute C ABI layout')
	}
	mut ok := false
	defer {
		if !ok {
			lay.destroy()
		}
	}
	mut h := fnv1a_64_offset_basis
	for i in 0 .. c_abi_hash_domain.len {
		h = fnv1a_u8(h, c_abi_hash_domain[i])
	}
	h = fnv1a_u8(h, 0)
	for i in 0 .. count {
		fv := s.field_at(i) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			return errors.new_literal(err_uninitialized, .invalid_input, 'failed to read schema field')
		}
		off := lay.field_offset(i) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			return errors.new_literal(err_out_of_bounds, .invalid_input, 'layout field offset out of bounds')
		}
		sp := specs[i]
		h = fnv1a_u32_be(h, fv.id)
		h = fnv1a_u8(h, u8(int(fv.kind)))
		h = fnv1a_u64_be(h, off)
		h = fnv1a_u64_be(h, sp.size)
		h = fnv1a_u64_be(h, sp.align)
	}
	h = fnv1a_u64_be(h, lay.size_bytes())
	h = fnv1a_u64_be(h, lay.alignment())
	h = fnv1a_u64_be(h, lay.stride_bytes())
	ok = true
	return CAbiLayout{
		lay:   lay
		hash:  h
		valid: true
	}
}

// size_bytes returns the aligned total C struct size in bytes (0 if invalid).
pub fn (l &CAbiLayout) size_bytes() u64 {
	return if l.valid { l.lay.size_bytes() } else { 0 }
}

// alignment returns the C struct alignment in bytes (0 if invalid).
pub fn (l &CAbiLayout) alignment() u64 {
	return if l.valid { l.lay.alignment() } else { 0 }
}

// stride_bytes returns the C array element stride in bytes (0 if invalid).
pub fn (l &CAbiLayout) stride_bytes() u64 {
	return if l.valid { l.lay.stride_bytes() } else { 0 }
}

// padding_bytes returns total internal plus trailing padding bytes (0 if invalid).
pub fn (l &CAbiLayout) padding_bytes() u64 {
	return if l.valid { l.lay.padding_bytes() } else { 0 }
}

// field_count returns the number of fields in the layout (0 if invalid).
pub fn (l &CAbiLayout) field_count() int {
	return if l.valid { l.lay.field_count() } else { 0 }
}

// field_offset returns the byte offset of field index.
pub fn (l &CAbiLayout) field_offset(index int) !u64 {
	if !l.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized C ABI layout')
	}
	if index < 0 || index >= l.lay.field_count() {
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'field index out of bounds')
	}
	return l.lay.field_offset(index) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'field index out of bounds')
	}
}

// layout_hash returns the normative 64-bit FNV-1a layout hash (0 if invalid).
pub fn (l &CAbiLayout) layout_hash() u64 {
	return if l.valid { l.hash } else { 0 }
}

// destroy releases owned layout metadata idempotently under -gc none.
pub fn (mut l CAbiLayout) destroy() {
	l.lay.destroy()
	l.hash = 0
	l.valid = false
}
