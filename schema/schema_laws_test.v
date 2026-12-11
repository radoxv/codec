module schema

import base.errors

struct Rng {
mut:
	s u64
}

fn (mut r Rng) next() u64 {
	r.s += u64(0x9e3779b97f4a7c15)
	mut z := r.s
	z = (z ^ (z >> 30)) * u64(0xbf58476d1ce4e5b9)
	z = (z ^ (z >> 27)) * u64(0x94d049bb133111eb)
	return z ^ (z >> 31)
}

fn law_limits() SchemaLimits {
	return SchemaLimits{
		max_fields:     32
		max_name_bytes: 64
	}
}

fn make_field_name(idx int) string {
	return match idx {
		0 { 'f0' }
		1 { 'f1' }
		2 { 'f2' }
		3 { 'f3' }
		4 { 'f4' }
		5 { 'f5' }
		6 { 'f6' }
		7 { 'f7' }
		8 { 'f8' }
		9 { 'f9' }
		10 { 'f10' }
		else { 'fx' }
	}
}

fn kind_from_idx(idx int) FieldKind {
	return match idx % 13 {
		0 { .bool_t }
		1 { .i8_t }
		2 { .i16_t }
		3 { .i32_t }
		4 { .i64_t }
		5 { .u8_t }
		6 { .u16_t }
		7 { .u32_t }
		8 { .u64_t }
		9 { .f32_t }
		10 { .f64_t }
		11 { .bytes_t }
		else { .string_t }
	}
}

fn req_from_idx(idx int) FieldRequirement {
	return match idx % 3 {
		0 { .required }
		1 { .optional }
		else { .deprecated }
	}
}

fn test_law_order_independent_fingerprint() {
	lim := law_limits()
	ver := SchemaVersion{
		major: 1
		minor: 2
		patch: 3
	}
	mut rng := Rng{
		s: u64(0x123456789abcdef0)
	}
	mut base_specs := []FieldSpec{cap: 8}
	defer {
		unsafe { base_specs.free() }
	}
	for i := 0; i < 8; i++ {
		base_specs << FieldSpec{
			id:          u32(i * 3 + 1)
			name:        make_field_name(i)
			kind:        kind_from_idx(i)
			requirement: req_from_idx(i)
		}
	}
	mut s_base := new_schema('LawOrder', ver, base_specs, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		s_base.destroy()
	}
	expected := s_base.fingerprint() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut perm := []FieldSpec{cap: 8}
	defer {
		unsafe { perm.free() }
	}
	for s in base_specs {
		perm << s
	}
	for _ in 0 .. 20 {
		for i := perm.len - 1; i > 0; i-- {
			j := int(rng.next() % u64(i + 1))
			tmp := perm[i]
			perm[i] = perm[j]
			perm[j] = tmp
		}
		mut sp := new_schema('LawOrder', ver, perm, lim) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		fp := sp.fingerprint() or {
			sp.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		sp.destroy()
		assert fp == expected
	}
}

fn test_law_compatibility_reflexivity_duality_and_full_equivalence() {
	lim := law_limits()
	ver := SchemaVersion{
		major: 1
	}
	mut rng := Rng{
		s: u64(0xfeedfacecafebeef)
	}
	for _ in 0 .. 30 {
		n_a := int(rng.next() % 4) + 1
		n_b := int(rng.next() % 4) + 1
		mut specs_a := []FieldSpec{cap: n_a}
		mut specs_b := []FieldSpec{cap: n_b}
		for i := 0; i < n_a; i++ {
			id := u32(i + 1)
			specs_a << FieldSpec{
				id:          id
				name:        make_field_name(i)
				kind:        kind_from_idx(int(rng.next()))
				requirement: req_from_idx(int(rng.next()))
			}
		}
		for i := 0; i < n_b; i++ {
			id := u32(i + 1)
			specs_b << FieldSpec{
				id:          id
				name:        make_field_name(i)
				kind:        kind_from_idx(int(rng.next()))
				requirement: req_from_idx(int(rng.next()))
			}
		}
		mut sa := new_schema('A', ver, specs_a, lim) or {
			unsafe {
				specs_a.free()
				specs_b.free()
			}
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut sb := new_schema('B', ver, specs_b, lim) or {
			sa.destroy()
			unsafe {
				specs_a.free()
				specs_b.free()
			}
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		unsafe {
			specs_a.free()
			specs_b.free()
		}

		// Reflexivity
		mut r_self := sa.compatible(&sa, .full, .exact_only) or {
			sa.destroy()
			sb.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert r_self.is_compatible()
		r_self.destroy()

		// Duality: B.compatible(A, .backward) == A.compatible(B, .forward)
		mut b_back_a := sb.compatible(&sa, .backward, .exact_only) or {
			sa.destroy()
			sb.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut a_fwd_b := sa.compatible(&sb, .forward, .exact_only) or {
			b_back_a.destroy()
			sa.destroy()
			sb.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert b_back_a.is_compatible() == a_fwd_b.is_compatible()
		b_back_a.destroy()
		a_fwd_b.destroy()

		// Full Equivalence: full == backward && forward
		mut rep_back := sb.compatible(&sa, .backward, .allow_widening) or {
			sa.destroy()
			sb.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut rep_fwd := sb.compatible(&sa, .forward, .allow_widening) or {
			rep_back.destroy()
			sa.destroy()
			sb.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut rep_full := sb.compatible(&sa, .full, .allow_widening) or {
			rep_back.destroy()
			rep_fwd.destroy()
			sa.destroy()
			sb.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert rep_full.is_compatible() == (rep_back.is_compatible() && rep_fwd.is_compatible())
		rep_back.destroy()
		rep_fwd.destroy()
		rep_full.destroy()

		sa.destroy()
		sb.destroy()
	}
}
