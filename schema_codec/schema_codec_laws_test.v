module schema_codec

import base.errors
import codec
import codec.schema
import kernels.bytes
import math

fn splitmix64(mut state &u64) u64 {
	unsafe {
		*state += u64(0x9e3779b97f4a7c15)
		mut z := *state
		z = (z ^ (z >> 30)) * u64(0xbf58476d1ce4e5b9)
		z = (z ^ (z >> 27)) * u64(0x94d049bb133111eb)
		return z ^ (z >> 31)
	}
}

fn law_codec_limits() codec.Limits {
	return codec.Limits{
		max_frame_bytes:   65536
		max_nesting_depth: 16
		max_elements:      64
		max_string_bytes:  4096
	}
}

fn law_schema_limits() schema.SchemaLimits {
	return schema.SchemaLimits{
		max_fields:     32
		max_name_bytes: 64
	}
}

fn law_schema_ptr(name string, ver schema.SchemaVersion, specs []schema.FieldSpec) !&schema.Schema {
	s := schema.new_schema(name, ver, specs, law_schema_limits())!
	mut p := unsafe { &schema.Schema(vcalloc(int(sizeof(schema.Schema)))) }
	assert p != unsafe { nil }
	unsafe {
		*p = s
	}
	return p
}

fn free_law_schema_ptr(mut p &schema.Schema) {
	p.destroy()
	unsafe { free(p) }
}

fn law_compile_ptr(s &schema.Schema, format WireFormat) !&CompiledCodec {
	cc := compile(s, format, .canonical, .reject, law_codec_limits())!
	mut p := unsafe { &CompiledCodec(vcalloc(int(sizeof(CompiledCodec)))) }
	assert p != unsafe { nil }
	unsafe {
		*p = cc
	}
	return p
}

fn free_law_compiled_ptr(mut p &CompiledCodec) {
	p.destroy()
	unsafe { free(p) }
}

fn law_record_ptr(s &schema.Schema) !&Record {
	rec := new_record(s)!
	mut p := unsafe { &Record(vcalloc(int(sizeof(Record)))) }
	assert p != unsafe { nil }
	unsafe {
		*p = rec
	}
	return p
}

fn law_decode_ptr(c &CompiledCodec, src []u8) !&Record {
	rec := decode_record(c, src)!
	mut p := unsafe { &Record(vcalloc(int(sizeof(Record)))) }
	assert p != unsafe { nil }
	unsafe {
		*p = rec
	}
	return p
}

fn free_law_record_ptr(mut p &Record) {
	p.destroy()
	unsafe { free(p) }
}

fn build_all_kinds_schema_ptr() !&schema.Schema {
	specs := [
		schema.FieldSpec{
			id:          1
			name:        'b'
			kind:        .bool_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        's8'
			kind:        .i8_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          3
			name:        's16'
			kind:        .i16_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          4
			name:        's32'
			kind:        .i32_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          5
			name:        's64'
			kind:        .i64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          6
			name:        'u8'
			kind:        .u8_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          7
			name:        'u16'
			kind:        .u16_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          8
			name:        'u32'
			kind:        .u32_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          9
			name:        'u64'
			kind:        .u64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          10
			name:        'f32'
			kind:        .f32_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          11
			name:        'f64'
			kind:        .f64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          12
			name:        'raw'
			kind:        .bytes_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          13
			name:        'txt'
			kind:        .string_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs.free() }
	}
	return law_schema_ptr('AllKinds', schema.SchemaVersion{ major: 1 }, specs)
}

fn test_law_wire_roundtrip_all_kinds_protobuf_and_cbor() {
	mut s := build_all_kinds_schema_ptr() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_schema_ptr(mut s)
	}
	mut pb := law_compile_ptr(s, .protobuf_wire) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_compiled_ptr(mut pb)
	}
	mut cb := law_compile_ptr(s, .cbor_rfc8949) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_compiled_ptr(mut cb)
	}

	mut rec := law_record_ptr(s) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_record_ptr(mut rec)
	}

	mut raw_val := []u8{len: 3}
	defer {
		unsafe { raw_val.free() }
	}

	mut seed := u64(0x123456789abcdef0)
	for iter := 0; iter < 16; iter++ {
		b_val := (splitmix64(mut &seed) & 1) == 1
		s8_val := i64(i8(splitmix64(mut &seed) & 0xff))
		s16_val := i64(i16(splitmix64(mut &seed) & 0xffff))
		s32_val := i64(i32(splitmix64(mut &seed) & 0xffffffff))
		s64_val := if iter == 0 {
			i64(-9223372036854775807 - 1)
		} else {
			i64(splitmix64(mut &seed))
		}
		u8_val := splitmix64(mut &seed) & 0xff
		u16_val := splitmix64(mut &seed) & 0xffff
		u32_val := splitmix64(mut &seed) & 0xffffffff
		u64_val := if iter == 0 { u64(0xffffffffffffffff) } else { splitmix64(mut &seed) }
		f32_val := f64(f32(f64(i32(splitmix64(mut &seed) & 0xffff)) / 8.0))
		f64_val := f64(i64(splitmix64(mut &seed) & 0xffffffff)) / 16.0
		raw_val[0] = u8(iter)
		raw_val[1] = u8(iter + 1)
		raw_val[2] = u8(iter + 2)
		txt_val := if iter == 0 { '' } else { 'law-utf8-ok' }

		rec.set_bool(1, b_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_i64(2, s8_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_i64(3, s16_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_i64(4, s32_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_i64(5, s64_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_u64(6, u8_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_u64(7, u16_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_u64(8, u32_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_u64(9, u64_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_f64(10, f32_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_f64(11, f64_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_bytes(12, raw_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		rec.set_string(13, txt_val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}

		pb_bytes := encode_record(pb, rec) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut pb_dec := law_decode_ptr(pb, pb_bytes) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			unsafe { pb_bytes.free() }
			assert false
			return
		}
		assert pb_dec.get_bool(1) or { !b_val } == b_val
		assert pb_dec.get_i64(2) or { 0 } == s8_val
		assert pb_dec.get_i64(3) or { 0 } == s16_val
		assert pb_dec.get_i64(4) or { 0 } == s32_val
		assert pb_dec.get_i64(5) or { 0 } == s64_val
		assert pb_dec.get_u64(6) or { 0 } == u8_val
		assert pb_dec.get_u64(7) or { 0 } == u16_val
		assert pb_dec.get_u64(8) or { 0 } == u32_val
		assert pb_dec.get_u64(9) or { 0 } == u64_val
		assert math.f32_bits(f32(pb_dec.get_f64(10) or { 0.0 })) == math.f32_bits(f32(f32_val))
		assert math.f64_bits(pb_dec.get_f64(11) or { 0.0 }) == math.f64_bits(f64_val)
		assert bytes.equal_bytes(pb_dec.get_bytes_view(12) or { []u8{} }, raw_val)
		assert pb_dec.get_string_view(13) or { '__err__' } == txt_val
		free_law_record_ptr(mut pb_dec)
		unsafe { pb_bytes.free() }

		cb_bytes := encode_record(cb, rec) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut cb_dec := law_decode_ptr(cb, cb_bytes) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			unsafe { cb_bytes.free() }
			assert false
			return
		}
		assert cb_dec.get_bool(1) or { !b_val } == b_val
		assert cb_dec.get_i64(2) or { 0 } == s8_val
		assert cb_dec.get_i64(3) or { 0 } == s16_val
		assert cb_dec.get_i64(4) or { 0 } == s32_val
		assert cb_dec.get_i64(5) or { 0 } == s64_val
		assert cb_dec.get_u64(6) or { 0 } == u8_val
		assert cb_dec.get_u64(7) or { 0 } == u16_val
		assert cb_dec.get_u64(8) or { 0 } == u32_val
		assert cb_dec.get_u64(9) or { 0 } == u64_val
		assert math.f32_bits(f32(cb_dec.get_f64(10) or { 0.0 })) == math.f32_bits(f32(f32_val))
		assert math.f64_bits(cb_dec.get_f64(11) or { 0.0 }) == math.f64_bits(f64_val)
		assert bytes.equal_bytes(cb_dec.get_bytes_view(12) or { []u8{} }, raw_val)
		assert cb_dec.get_string_view(13) or { '__err__' } == txt_val
		free_law_record_ptr(mut cb_dec)
		unsafe { cb_bytes.free() }
	}
}

fn test_law_canonical_idempotence_and_unknown_preservation_cbor() {
	specs_v2 := [
		schema.FieldSpec{
			id:          1
			name:        'a'
			kind:        .u32_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          5
			name:        'b'
			kind:        .string_t
			requirement: .optional
		},
		schema.FieldSpec{
			id:          9
			name:        'c'
			kind:        .f64_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs_v2.free() }
	}
	specs_v1 := [
		schema.FieldSpec{
			id:          1
			name:        'a'
			kind:        .u32_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          9
			name:        'c'
			kind:        .f64_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs_v1.free() }
	}
	mut s2 := law_schema_ptr('UnkCbor', schema.SchemaVersion{ major: 2 }, specs_v2) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_schema_ptr(mut s2)
	}
	mut s1 := law_schema_ptr('UnkCbor', schema.SchemaVersion{ major: 1 }, specs_v1) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_schema_ptr(mut s1)
	}
	mut enc2 := law_compile_ptr(s2, .cbor_rfc8949) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_compiled_ptr(mut enc2)
	}
	mut dec1_pres := unsafe { &CompiledCodec(vcalloc(int(sizeof(CompiledCodec)))) }
	assert dec1_pres != unsafe { nil }
	unsafe {
		*dec1_pres = compile(s1, .cbor_rfc8949, .canonical, .preserve, law_codec_limits()) or {
			errors.destroy_error_payload(err)
			err.free()
			free(dec1_pres)
			assert false
			return
		}
	}
	defer {
		free_law_compiled_ptr(mut dec1_pres)
	}

	mut r2 := law_record_ptr(s2) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_record_ptr(mut r2)
	}
	r2.set_u64(1, 11) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	r2.set_string(5, 'mid') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	r2.set_f64(9, 1.5) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	wire2 := encode_record(enc2, r2) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		unsafe { wire2.free() }
	}

	mut r1 := law_decode_ptr(dec1_pres, wire2) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_record_ptr(mut r1)
	}
	assert r1.unknown_count() == 1
	re_wire := encode_record(dec1_pres, r1) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		unsafe { re_wire.free() }
	}
	assert bytes.equal_bytes(re_wire, wire2)
}

fn test_law_migration_conservation_and_lossy_honesty() {
	specs_a := [
		schema.FieldSpec{
			id:          1
			name:        'k'
			kind:        .u16_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'v'
			kind:        .string_t
			requirement: .optional
		},
	]
	defer {
		unsafe { specs_a.free() }
	}
	specs_b := [
		schema.FieldSpec{
			id:          1
			name:        'k'
			kind:        .u64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'v'
			kind:        .string_t
			requirement: .optional
		},
		schema.FieldSpec{
			id:          3
			name:        'added'
			kind:        .bool_t
			requirement: .required
			default_val: schema.ScalarDefault{
				kind:   .bool_val
				bool_v: true
			}
		},
	]
	defer {
		unsafe { specs_b.free() }
	}
	mut sa := law_schema_ptr('Cons', schema.SchemaVersion{ major: 1 }, specs_a) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_schema_ptr(mut sa)
	}
	mut sb := law_schema_ptr('Cons', schema.SchemaVersion{ major: 2 }, specs_b) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		free_law_schema_ptr(mut sb)
	}
	mut m := unsafe { &Migration(vcalloc(int(sizeof(Migration)))) }
	assert m != unsafe { nil }
	unsafe {
		*m = plan_migration(sa, sb, .forbid_lossy, .allow_widening) or {
			errors.destroy_error_payload(err)
			err.free()
			free(m)
			assert false
			return
		}
	}
	assert !m.is_lossy()
	assert m.dropped_field_ids().len == 0

	mut ra := law_record_ptr(sa) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		m.destroy()
		unsafe { free(m) }
		assert false
		return
	}
	defer {
		free_law_record_ptr(mut ra)
	}
	ra.set_u64(1, 512) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		m.destroy()
		unsafe { free(m) }
		assert false
		return
	}
	ra.set_string(2, 'kept') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		m.destroy()
		unsafe { free(m) }
		assert false
		return
	}
	mut rb := unsafe { &Record(vcalloc(int(sizeof(Record)))) }
	assert rb != unsafe { nil }
	unsafe {
		*rb = m.apply(ra) or {
			errors.destroy_error_payload(err)
			err.free()
			free(rb)
			m.destroy()
			free(m)
			assert false
			return
		}
	}
	m.destroy()
	unsafe { free(m) }
	assert rb.get_u64(1) or { 0 } == 512
	assert rb.get_string_view(2) or { '' } == 'kept'
	assert rb.get_bool(3) or { false } == true
	free_law_record_ptr(mut rb)
}
