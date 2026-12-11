module interop

import base.errors
import codec.schema

struct LawRng {
mut:
	state u64
}

fn new_law_rng(seed u64) LawRng {
	return LawRng{
		state: seed
	}
}

fn (mut r LawRng) next_u64() u64 {
	r.state += u64(0x9e3779b97f4a7c15)
	mut z := r.state
	z = (z ^ (z >> 30)) * u64(0xbf58476d1ce4e5b9)
	z = (z ^ (z >> 27)) * u64(0x94d049bb133111eb)
	return z ^ (z >> 31)
}

fn scalar_kind_from_index(idx int) (schema.FieldKind, u64, u64) {
	return match idx % 11 {
		0 { schema.FieldKind.bool_t, u64(1), u64(1) }
		1 { schema.FieldKind.i8_t, u64(1), u64(1) }
		2 { schema.FieldKind.i16_t, u64(2), u64(2) }
		3 { schema.FieldKind.i32_t, u64(4), u64(4) }
		4 { schema.FieldKind.i64_t, u64(8), u64(8) }
		5 { schema.FieldKind.u8_t, u64(1), u64(1) }
		6 { schema.FieldKind.u16_t, u64(2), u64(2) }
		7 { schema.FieldKind.u32_t, u64(4), u64(4) }
		8 { schema.FieldKind.u64_t, u64(8), u64(8) }
		9 { schema.FieldKind.f32_t, u64(4), u64(4) }
		else { schema.FieldKind.f64_t, u64(8), u64(8) }
	}
}

fn test_law_abi_compatibility() {
	mut rng := new_law_rng(0x1122334455667788)
	for _ in 0 .. 100 {
		maj := u16((rng.next_u64() % 10) + 1)
		min_p := u16(rng.next_u64() % 20)
		min_c := u16(rng.next_u64() % 20)
		h := rng.next_u64()
		p := new_abi_version(maj, min_p, 0, h) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		c := new_abi_version(maj, min_c, 0, h) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		// Reflexivity
		assert p.compatible(p)
		// Directional minor compatibility
		assert p.compatible(c) == (min_p >= min_c)
		// High-bit hash flip always incompatible
		c_flip := new_abi_version(maj, 0, 0, h ^ (u64(1) << 63)) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert !p.compatible(c_flip)
	}
}

fn test_law_c_layout_alignment_and_order_invariance() {
	mut rng := new_law_rng(0xdeadbeefcafebabe)
	lim := schema.SchemaLimits{
		max_fields:     16
		max_name_bytes: 32
	}
	ver := schema.SchemaVersion{
		major: 1
	}
	field_names := ['f0', 'f1', 'f2', 'f3', 'f4', 'f5', 'f6', 'f7', 'f8', 'f9', 'f10', 'f11']
	defer {
		unsafe {
			(&array(&field_names)).free()
		}
	}
	for _ in 0 .. 40 {
		n := int(rng.next_u64() % 8) + 1
		mut specs := []schema.FieldSpec{cap: n}
		mut perm := []schema.FieldSpec{cap: n}
		mut sizes := []u64{cap: n}
		mut aligns := []u64{cap: n}
		for i in 0 .. n {
			kind, sz, al := scalar_kind_from_index(int(rng.next_u64() % 11))
			sp := schema.FieldSpec{
				id:          u32(i + 1)
				name:        field_names[i]
				kind:        kind
				requirement: .required
			}
			specs << sp
			perm << sp
			sizes << sz
			aligns << al
		}
		// Reverse perm to test order invariance
		for i := 0; i < n / 2; i++ {
			tmp := perm[i]
			perm[i] = perm[n - 1 - i]
			perm[n - 1 - i] = tmp
		}

		mut s1 := schema.new_schema('Law1', ver, specs, lim) or {
			unsafe {
				specs.free()
				perm.free()
				sizes.free()
				aligns.free()
			}
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut s2 := schema.new_schema('Law2', ver, perm, lim) or {
			s1.destroy()
			unsafe {
				specs.free()
				perm.free()
				sizes.free()
				aligns.free()
			}
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut l1 := c_abi_layout(&s1) or {
			s1.destroy()
			s2.destroy()
			unsafe {
				specs.free()
				perm.free()
				sizes.free()
				aligns.free()
			}
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut l2 := c_abi_layout(&s2) or {
			l1.destroy()
			s1.destroy()
			s2.destroy()
			unsafe {
				specs.free()
				perm.free()
				sizes.free()
				aligns.free()
			}
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}

		assert l1.layout_hash() == l2.layout_hash()
		assert l1.size_bytes() == l2.size_bytes()
		assert l1.alignment() == l2.alignment()
		assert l1.size_bytes() % l1.alignment() == 0
		assert l1.size_bytes() == l1.stride_bytes()

		mut prev_end := u64(0)
		for i in 0 .. n {
			off := l1.field_offset(i) or {
				errors.destroy_error_payload(err)
				unsafe {
					err.free()
				}
				assert false
				return
			}
			assert off % aligns[i] == 0
			assert off >= prev_end
			prev_end = off + sizes[i]
		}
		assert prev_end <= l1.size_bytes()

		l1.destroy()
		l2.destroy()
		s1.destroy()
		s2.destroy()
		unsafe {
			specs.free()
			perm.free()
			sizes.free()
			aligns.free()
		}
	}
}

struct LawFreeCounter {
mut:
	calls int
}

fn law_free_cb(ptr voidptr, len u64, ctx voidptr) {
	_ = ptr
	_ = len
	if ctx != unsafe { nil } {
		mut c := unsafe { &LawFreeCounter(ctx) }
		c.calls++
	}
}

fn test_law_foreign_buffer_once_only() {
	mut rng := new_law_rng(0xfeedface12345678)
	mut buf := [u8(1), 2, 3, 4]
	defer {
		unsafe {
			buf.free()
		}
	}
	for _ in 0 .. 25 {
		mut ctr := LawFreeCounter{}
		mut fb := adopt_foreign_buffer(buf.data, 4, law_free_cb, &ctr, 64) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		n_close := int(rng.next_u64() % 5) + 1
		for _ in 0 .. n_close {
			fb.close()
		}
		fb.destroy()
		assert ctr.calls == 1
	}
}

fn test_law_zero_unwind_status_mapping() {
	codes := [
		err_invalid_policy,
		err_uninitialized,
		err_abi_incompatible,
		err_layout_unsupported,
		err_invalid_buffer,
		err_missing_free_fn,
		err_closed,
		err_trust_not_acked,
		err_load_failed,
		err_symbol_not_found,
		err_interior_nul,
		err_buffer_too_small,
		err_limit_exceeded,
		err_out_of_bounds,
		err_foreign_call_failed,
	]
	cats := [
		errors.Code.invalid_input,
		errors.Code.invalid_input,
		errors.Code.conflict,
		errors.Code.unsupported,
		errors.Code.invalid_input,
		errors.Code.invalid_input,
		errors.Code.closed,
		errors.Code.invalid_input,
		errors.Code.unavailable,
		errors.Code.not_found,
		errors.Code.invalid_input,
		errors.Code.limit_exceeded,
		errors.Code.limit_exceeded,
		errors.Code.invalid_input,
		errors.Code.internal,
	]
	defer {
		unsafe {
			codes.free()
			cats.free()
		}
	}
	for i in 0 .. codes.len {
		err := errors.new_literal(codes[i], cats[i], 'law')
		st := status_from_error(err)
		assert i32(st) < 0
		assert status_from_i32(i32(st)) == st
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn identity_abi_fn(args &AbiArg, argc i32, out &AbiArg, ctx voidptr) i32 {
	_ = ctx
	if argc != 1 || args == unsafe { nil } || out == unsafe { nil } {
		return i32(AbiStatus.invalid_input)
	}
	unsafe {
		*out = args[0]
	}
	return 0
}

fn check_roundtrip_step(mut cf CallFrame, v_u64 u64) {
	v_i64 := i64(v_u64)
	v_u32 := u32(v_u64)
	v_i32 := i32(v_u32)

	cf.reset()
	cf.push(arg_u64(v_u64)) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	out_u64 := cf.call(identity_abi_fn, unsafe { nil }) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	got_u64 := out_u64.as_u64() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert got_u64 == v_u64

	cf.reset()
	cf.push(arg_i64(v_i64)) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	out_i64 := cf.call(identity_abi_fn, unsafe { nil }) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	got_i64 := out_i64.as_i64() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert got_i64 == v_i64

	cf.reset()
	cf.push(arg_u32(v_u32)) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	out_u32 := cf.call(identity_abi_fn, unsafe { nil }) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	got_u32 := out_u32.as_u32() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert got_u32 == v_u32

	cf.reset()
	cf.push(arg_i32(v_i32)) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	out_i32 := cf.call(identity_abi_fn, unsafe { nil }) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	got_i32 := out_i32.as_i32() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert got_i32 == v_i32
}

fn test_law_abi_arg_roundtrip() {
	mut rng := new_law_rng(0x9876543210abcdef)
	mut cf := new_call_frame(1) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		cf.destroy()
	}

	for _ in 0 .. 50 {
		check_roundtrip_step(mut cf, rng.next_u64())
	}
}
