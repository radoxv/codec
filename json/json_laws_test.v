module json

import base.errors
import kernels.bytes
import math

struct SplitMix64 {
mut:
	state u64
}

fn (mut r SplitMix64) next_u64() u64 {
	r.state += u64(0x9e3779b97f4a7c15)
	mut z := r.state
	z = (z ^ (z >> 30)) * u64(0xbf58476d1ce4e5b9)
	z = (z ^ (z >> 27)) * u64(0x94d049bb133111eb)
	return z ^ (z >> 31)
}

fn laws_limits() JsonLimits {
	return JsonLimits{
		max_bytes:        65536
		max_depth:        16
		max_tokens:       4096
		max_string_bytes: 1024
		max_members:      128
	}
}

fn encode_roundtrip_sample(a_val i64, b_val bool, c_val f64, mut buf []u8, lim JsonLimits) int {
	mut enc := new_encoder_into(mut buf, lim, .minimal) or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.begin_object() or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.write_key('a') or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.write_i64(a_val) or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.write_key('b') or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.write_bool(b_val) or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.write_key('c') or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.write_f64(c_val) or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.write_key('s') or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.write_string('line1\n"q"\t😀') or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.write_key('n') or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.write_null() or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.end_object() or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	enc.finish() or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	return enc.written_len()
}

fn check_bool_field(root JsonView, key string, expected bool) {
	v := root.get(key) or {
		assert false
		return
	}
	b := v.as_bool() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert b == expected
}

fn verify_roundtrip_sample(encoded []u8, a_val i64, b_val bool, c_val f64, lim JsonLimits) {
	mut doc := parse(encoded, lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	root := doc.root() or {
		doc.destroy()
		errors.destroy_error(err)
		assert false
		return
	}
	a_view := root.get('a') or {
		doc.destroy()
		assert false
		return
	}
	got_a := a_view.as_i64() or {
		doc.destroy()
		errors.destroy_error(err)
		assert false
		return
	}
	assert got_a == a_val
	check_bool_field(root, 'b', b_val)
	c_view := root.get('c') or {
		doc.destroy()
		assert false
		return
	}
	got_c := c_view.as_f64() or {
		doc.destroy()
		errors.destroy_error(err)
		assert false
		return
	}
	assert math.abs(got_c - c_val) < 1e-9
	s_view := root.get('s') or {
		doc.destroy()
		assert false
		return
	}
	got_s := s_view.as_string() or {
		doc.destroy()
		errors.destroy_error(err)
		assert false
		return
	}
	assert got_s == 'line1\n"q"\t😀'
	if got_s.len > 0 {
		unsafe { got_s.free() }
	}
	n_view := root.get('n') or {
		doc.destroy()
		assert false
		return
	}
	assert n_view.kind() == .null_val
	doc.destroy()
}

fn run_roundtrip_iter(mut rng SplitMix64, mut buf []u8, lim JsonLimits) {
	a_val := i64(rng.next_u64() & u64(0x7fffffff)) - i64(0x3fffffff)
	b_val := (rng.next_u64() & 1) == 1
	c_val := f64(int(rng.next_u64() % 10000)) / 100.0
	n := encode_roundtrip_sample(a_val, b_val, c_val, mut buf, lim)
	verify_roundtrip_sample(buf[0..n], a_val, b_val, c_val, lim)
}

fn test_law_encode_decode_roundtrip_seeded() {
	lim := laws_limits()
	mut rng := SplitMix64{
		state: 0x123456789abcdef0
	}
	mut buf := []u8{len: 4096}
	defer {
		unsafe { buf.free() }
	}
	for iter := 0; iter < 50; iter++ {
		run_roundtrip_iter(mut rng, mut buf, lim)
	}
}

fn test_law_canonical_determinism_and_idempotence() {
	lim := laws_limits()
	p1 := '{"z":1,"\\u0061":{"d":4,"b":2,"c":3},"m":[3,2,1]}'.bytes()
	p2 := '{"m":[3,2,1],"a":{"c":3,"b":2,"d":4},"z":1}'.bytes()
	defer {
		unsafe {
			p1.free()
			p2.free()
		}
	}
	mut d1 := parse(p1, lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		d1.destroy()
	}
	mut d2 := parse(p2, lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		d2.destroy()
	}
	mut o1 := []u8{len: 256}
	mut o2 := []u8{len: 256}
	mut o3 := []u8{len: 256}
	defer {
		unsafe {
			o1.free()
			o2.free()
			o3.free()
		}
	}
	n1 := encode_canonical_from_view_into(mut o1, d1.root() or {
		errors.destroy_error(err)
		assert false
		return
	}, lim, .minimal) or {
		errors.destroy_error(err)
		assert false
		return
	}
	n2 := encode_canonical_from_view_into(mut o2, d2.root() or {
		errors.destroy_error(err)
		assert false
		return
	}, lim, .minimal) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert n1 == n2
	assert bytes.equal_bytes(o1[0..n1], o2[0..n2])

	// Idempotence: canon(canon(x)) == canon(x)
	mut d3 := parse(o1[0..n1], lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		d3.destroy()
	}
	n3 := encode_canonical_from_view_into(mut o3, d3.root() or {
		errors.destroy_error(err)
		assert false
		return
	}, lim, .minimal) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert n1 == n3
	assert bytes.equal_bytes(o1[0..n1], o3[0..n3])
}

fn test_law_strict_rfc8259_rejection() {
	lim := laws_limits()
	bad_cases := [
		'',
		'   \t\n\r ',
		'[1,]',
		'{"a":1,}',
		'/*comment*/{}',
		'{} trailing',
		'01',
		'-01',
		'+1',
		'1.',
		'.5',
		'1e',
		'NaN',
		'Infinity',
		'"\\uD800"',
		'"\\uDC00"',
		'"\\uDC00\\uD800"',
	]
	defer {
		unsafe { (&array(&bad_cases)).free() }
	}
	for c in bad_cases {
		b := c.bytes()
		if _ := parse(b, lim, .reject) {
			unsafe { b.free() }
			assert false
		} else {
			errors.destroy_error(err)
		}
		unsafe { b.free() }
	}
}

fn test_law_duplicate_key_policy() {
	lim := laws_limits()
	raw := '{"k":10,"\\u006b":20,"k":30}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	if _ := parse(raw, lim, .reject) {
		assert false
	} else {
		assert err.code() == err_duplicate_key
		errors.destroy_error(err)
	}
	mut doc := parse(raw, lim, .last_wins) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	root := doc.root() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert root.len() == 1
	assert (root.get('k') or {
		assert false
		return
	}).as_i64() or {
		errors.destroy_error(err)
		assert false
		return
	} == 30
	mut out := []u8{len: 64}
	defer {
		unsafe { out.free() }
	}
	n := encode_canonical_from_view_into(mut out, root, lim, .minimal) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert unsafe { tos(out.data, n) } == '{"k":30}'
}

fn test_law_f64_bit_exact_roundtrip_and_subnormals() {
	lim := laws_limits()
	mut rng := SplitMix64{
		state: u64(0x20261216ac30f64a)
	}
	mut buf := []u8{len: 512}
	defer {
		unsafe { buf.free() }
	}
	// 500 seeded random finite IEEE-754 f64 bit patterns spanning normal, subnormal,
	// extreme exponent, and negative values -> encode -> parse -> as_f64 -> exact 64 bits!
	for i := 0; i < 500; i++ {
		mut bits := rng.next_u64()
		if i < 64 {
			// Force subnormal exponent (biased exp == 0, non-zero mantissa)
			bits = (bits & u64(0x800fffffffffffff)) | u64(1)
		} else if i < 128 {
			// Force near-min-normal / near-max-normal exponents (1, 2, 0x7fd, 0x7fe)
			exp_sel := match i & 3 {
				0 { u64(1) }
				1 { u64(2) }
				2 { u64(0x7fd) }
				else { u64(0x7fe) }
			}
			bits = (bits & u64(0x800fffffffffffff)) | (exp_sel << 52)
		} else if ((bits >> 52) & u64(0x7ff)) == u64(0x7ff) {
			// Replace Inf/NaN with finite exponent
			bits &= ~(u64(1) << 52)
		}
		v := math.f64_from_bits(bits)
		mut enc := new_encoder_into(mut buf, lim, .minimal) or {
			errors.destroy_error(err)
			assert false
			return
		}
		enc.write_f64(v) or {
			errors.destroy_error(err)
			assert false
			return
		}
		enc.finish() or {
			errors.destroy_error(err)
			assert false
			return
		}
		n := enc.written_len()
		mut doc := parse(unsafe { buf[..n] }, lim, .reject) or {
			errors.destroy_error(err)
			assert false
			return
		}
		root := doc.root() or {
			doc.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		got := root.as_f64() or {
			doc.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		doc.destroy()
		assert math.f64_bits(got) == bits
	}
}
