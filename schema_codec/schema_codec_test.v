module schema_codec

import base.errors
import codec
import codec.schema
import kernels.bytes
import math

struct TestUserStruct {
	id     u32    @[schema.FieldId: 1]
	name   string @[schema.FieldId: 2]
	active bool   @[schema.FieldId: 3]
	score  f64    @[schema.FieldId: 4]
	tag    []u8   @[schema.FieldId: 5]
}

fn default_codec_limits() codec.Limits {
	return codec.Limits{
		max_frame_bytes:   65536
		max_nesting_depth: 16
		max_elements:      64
		max_string_bytes:  4096
	}
}

fn default_schema_limits() schema.SchemaLimits {
	return schema.SchemaLimits{
		max_fields:     32
		max_name_bytes: 64
	}
}

fn to_hex(data []u8) string {
	digits := '0123456789abcdef'
	mut raw := unsafe { malloc_noscan(data.len * 2 + 1) }
	for i := 0; i < data.len; i++ {
		b := data[i]
		unsafe {
			raw[i * 2] = digits[b >> 4]
			raw[i * 2 + 1] = digits[b & 0x0f]
		}
	}
	unsafe {
		raw[data.len * 2] = 0
		return tos(raw, data.len * 2)
	}
}

fn must_schema_ptr(name string, fields []schema.FieldSpec) &schema.Schema {
	mut p := unsafe { &schema.Schema(vcalloc(int(sizeof(schema.Schema)))) }
	assert p != unsafe { nil }
	unsafe {
		*p = schema.new_schema(name, schema.SchemaVersion{ major: 1 }, fields, default_schema_limits()) or {
			errors.destroy_error(err)
			panic('unexpected new_schema failure')
		}
	}
	return p
}

fn free_schema_ptr(mut p &schema.Schema) {
	p.destroy()
	unsafe { free(p) }
}

fn compile_ptr(s &schema.Schema, format WireFormat, determinism DeterminismPolicy, unknown UnknownFieldPolicy, limits codec.Limits) !&CompiledCodec {
	cc := compile(s, format, determinism, unknown, limits)!
	mut p := unsafe { &CompiledCodec(vcalloc(int(sizeof(CompiledCodec)))) }
	assert p != unsafe { nil }
	unsafe {
		*p = cc
	}
	return p
}

fn free_compiled_ptr(mut p &CompiledCodec) {
	p.destroy()
	unsafe { free(p) }
}

fn new_record_ptr(s &schema.Schema) !&Record {
	rec := new_record(s)!
	mut p := unsafe { &Record(vcalloc(int(sizeof(Record)))) }
	assert p != unsafe { nil }
	unsafe {
		*p = rec
	}
	return p
}

fn decode_record_ptr(c &CompiledCodec, src []u8) !&Record {
	rec := decode_record(c, src)!
	mut p := unsafe { &Record(vcalloc(int(sizeof(Record)))) }
	assert p != unsafe { nil }
	unsafe {
		*p = rec
	}
	return p
}

fn free_record_ptr(mut p &Record) {
	p.destroy()
	unsafe { free(p) }
}

fn test_protobuf_wire_golden_and_roundtrip() {
	specs := [
		schema.FieldSpec{
			id:          1
			name:        'delta'
			kind:        .i64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'msg'
			kind:        .string_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s := must_schema_ptr('PbGolden', specs)
	defer {
		free_schema_ptr(mut s)
	}
	mut cc := compile_ptr(s, .protobuf_wire, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cc)
	}
	mut rec := new_record_ptr(s) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut rec)
	}
	rec.set_i64(1, -77) or {
		errors.destroy_error(err)
		assert false
		return
	}
	rec.set_string(2, 'hi') or {
		errors.destroy_error(err)
		assert false
		return
	}
	enc := encode_record(cc, rec) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { enc.free() }
	}
	hex := to_hex(enc)
	defer {
		unsafe { hex.free() }
	}
	assert hex == '08990112026869'

	mut dec := decode_record_ptr(cc, enc) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert dec.get_i64(1) or { 0 } == -77
	assert dec.get_string_view(2) or { '' } == 'hi'
	free_record_ptr(mut dec)
}

fn test_cbor_rfc8949_canonical_golden_with_binary16_float() {
	specs := [
		schema.FieldSpec{
			id:          1
			name:        'delta'
			kind:        .i64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'msg'
			kind:        .string_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          3
			name:        'ratio'
			kind:        .f64_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s := must_schema_ptr('CborGolden', specs)
	defer {
		free_schema_ptr(mut s)
	}
	mut cc := compile_ptr(s, .cbor_rfc8949, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cc)
	}
	mut rec := new_record_ptr(s) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut rec)
	}
	rec.set_i64(1, -77) or {
		errors.destroy_error(err)
		assert false
		return
	}
	rec.set_string(2, 'hi') or {
		errors.destroy_error(err)
		assert false
		return
	}
	rec.set_f64(3, 1.5) or {
		errors.destroy_error(err)
		assert false
		return
	}
	enc := encode_record(cc, rec) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { enc.free() }
	}
	hex := to_hex(enc)
	defer {
		unsafe { hex.free() }
	}
	assert hex == 'a301384c0262686903f93e00'

	mut dec := decode_record_ptr(cc, enc) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert dec.get_i64(1) or { 0 } == -77
	assert dec.get_string_view(2) or { '' } == 'hi'
	assert dec.get_f64(3) or { 0.0 } == 1.5
	free_record_ptr(mut dec)
}

fn test_canonical_determinism_order_independent() {
	specs := [
		schema.FieldSpec{
			id:          10
			name:        'a'
			kind:        .u32_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'b'
			kind:        .bool_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          5
			name:        'c'
			kind:        .bytes_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s := must_schema_ptr('CanonOrder', specs)
	defer {
		free_schema_ptr(mut s)
	}
	mut pb := compile_ptr(s, .protobuf_wire, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut pb)
	}
	mut cb := compile_ptr(s, .cbor_rfc8949, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb)
	}

	mut r1 := new_record_ptr(s) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut r1)
	}
	mut r2 := new_record_ptr(s) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut r2)
	}

	payload := [u8(0xaa), 0xbb, 0xcc]
	defer {
		unsafe { payload.free() }
	}

	r1.set_u64(10, 42) or {
		errors.destroy_error(err)
		assert false
		return
	}
	r1.set_bool(2, true) or {
		errors.destroy_error(err)
		assert false
		return
	}
	r1.set_bytes(5, payload) or {
		errors.destroy_error(err)
		assert false
		return
	}

	r2.set_bytes(5, payload) or {
		errors.destroy_error(err)
		assert false
		return
	}
	r2.set_bool(2, true) or {
		errors.destroy_error(err)
		assert false
		return
	}
	r2.set_u64(10, 42) or {
		errors.destroy_error(err)
		assert false
		return
	}

	pb1 := encode_record(pb, r1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { pb1.free() }
	}
	pb2 := encode_record(pb, r2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { pb2.free() }
	}
	assert bytes.equal_bytes(pb1, pb2)

	cb1 := encode_record(cb, r1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { cb1.free() }
	}
	cb2 := encode_record(cb, r2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { cb2.free() }
	}
	assert bytes.equal_bytes(cb1, cb2)
}

fn test_unknown_field_policies_and_cross_format_rejection() {
	specs_v2 := [
		schema.FieldSpec{
			id:          1
			name:        'id'
			kind:        .u64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          7
			name:        'extra'
			kind:        .string_t
			requirement: .optional
		},
	]
	defer {
		unsafe { specs_v2.free() }
	}
	specs_v1 := [
		schema.FieldSpec{
			id:          1
			name:        'id'
			kind:        .u64_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs_v1.free() }
	}
	mut s_v2 := must_schema_ptr('UnkTest', specs_v2)
	defer {
		free_schema_ptr(mut s_v2)
	}
	mut s_v1 := must_schema_ptr('UnkTest', specs_v1)
	defer {
		free_schema_ptr(mut s_v1)
	}

	mut enc_v2 := compile_ptr(s_v2, .protobuf_wire, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut enc_v2)
	}
	mut r_v2 := new_record_ptr(s_v2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut r_v2)
	}
	r_v2.set_u64(1, 100) or {
		errors.destroy_error(err)
		assert false
		return
	}
	r_v2.set_string(7, 'ext') or {
		errors.destroy_error(err)
		assert false
		return
	}
	wire := encode_record(enc_v2, r_v2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { wire.free() }
	}

	mut rej := compile_ptr(s_v1, .protobuf_wire, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut rej)
	}
	if mut bad := decode_record(rej, wire) {
		bad.destroy()
		assert false
	} else {
		assert err.code() == err_unknown_field
		errors.destroy_error(err)
	}

	mut ign := compile_ptr(s_v1, .protobuf_wire, .canonical, .ignore, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut ign)
	}
	mut rec_ign := decode_record_ptr(ign, wire) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert rec_ign.unknown_count() == 0
	free_record_ptr(mut rec_ign)

	mut pres := compile_ptr(s_v1, .protobuf_wire, .canonical, .preserve, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut pres)
	}
	mut rec_pres := decode_record_ptr(pres, wire) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut rec_pres)
	}
	assert rec_pres.unknown_count() == 1
	uv := rec_pres.unknown_at(0) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert uv.source_format == .protobuf_wire
	assert uv.field_id == 7
	assert uv.wire_type == 2

	reencoded := encode_record(pres, rec_pres) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { reencoded.free() }
	}
	assert bytes.equal_bytes(reencoded, wire)

	mut cbor_pres := compile_ptr(s_v1, .cbor_rfc8949, .canonical, .preserve, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cbor_pres)
	}
	if bad_cross := encode_record(cbor_pres, rec_pres) {
		unsafe { bad_cross.free() }
		assert false
	} else {
		assert err.code() == err_incompatible_migration
		errors.destroy_error(err)
	}
}

fn test_missing_required_and_wire_rejections() {
	specs := [
		schema.FieldSpec{
			id:          1
			name:        'req'
			kind:        .u32_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s := must_schema_ptr('ReqTest', specs)
	defer {
		free_schema_ptr(mut s)
	}
	mut pb := compile_ptr(s, .protobuf_wire, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut pb)
	}
	mut cb := compile_ptr(s, .cbor_rfc8949, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb)
	}

	mut rec := new_record_ptr(s) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut rec)
	}
	if bad := encode_record(pb, rec) {
		unsafe { bad.free() }
		assert false
	} else {
		assert err.code() == err_missing_required
		errors.destroy_error(err)
	}

	empty_pb := []u8{}
	if mut bad_dec := decode_record(pb, empty_pb) {
		bad_dec.destroy()
		assert false
	} else {
		assert err.code() == err_missing_required
		errors.destroy_error(err)
	}

	indef_cbor := [u8(0xbf), 0xff]
	defer {
		unsafe { indef_cbor.free() }
	}
	if mut bad_cbor := decode_record(cb, indef_cbor) {
		bad_cbor.destroy()
		assert false
	} else {
		assert err.code() == err_non_canonical
		errors.destroy_error(err)
	}

	pb_group := [u8(11), 12]
	defer {
		unsafe { pb_group.free() }
	}
	if mut bad_grp := decode_record(pb, pb_group) {
		bad_grp.destroy()
		assert false
	} else {
		assert err.code() == err_corrupt_wire
		errors.destroy_error(err)
	}
}

fn test_cbor_float_edge_cases_and_canonical_strictness() {
	specs := [
		schema.FieldSpec{
			id:          1
			name:        'f'
			kind:        .f64_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s := must_schema_ptr('CborFloats', specs)
	defer {
		free_schema_ptr(mut s)
	}
	mut cb := compile_ptr(s, .cbor_rfc8949, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb)
	}
	mut rec := new_record_ptr(s) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut rec)
	}

	// -0.0 -> a1 01 f9 80 00
	rec.set_f64(1, math.f64_from_bits(u64(0x8000000000000000))) or {
		errors.destroy_error(err)
		assert false
		return
	}
	neg_zero := encode_record(cb, rec) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { neg_zero.free() }
	}
	exp_nz := [u8(0xa1), 0x01, 0xf9, 0x80, 0x00]
	defer {
		unsafe { exp_nz.free() }
	}
	assert bytes.equal_bytes(neg_zero, exp_nz)
	mut dec_nz := decode_record_ptr(cb, neg_zero) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert math.f64_bits(dec_nz.get_f64(1) or { 1.0 }) == u64(0x8000000000000000)
	free_record_ptr(mut dec_nz)

	// +Inf -> a1 01 f9 7c 00
	rec.set_f64(1, math.inf(1)) or {
		errors.destroy_error(err)
		assert false
		return
	}
	pos_inf := encode_record(cb, rec) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { pos_inf.free() }
	}
	exp_inf := [u8(0xa1), 0x01, 0xf9, 0x7c, 0x00]
	defer {
		unsafe { exp_inf.free() }
	}
	assert bytes.equal_bytes(pos_inf, exp_inf)

	// NaN -> a1 01 f9 7e 00
	rec.set_f64(1, math.nan()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	nan_enc := encode_record(cb, rec) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { nan_enc.free() }
	}
	exp_nan := [u8(0xa1), 0x01, 0xf9, 0x7e, 0x00]
	defer {
		unsafe { exp_nan.free() }
	}
	assert bytes.equal_bytes(nan_enc, exp_nan)

	// Non-canonical float64 encoding of 1.5 in canonical mode -> 30312
	non_canon_f64 := [u8(0xa1), 0x01, 0xfb, 0x3f, 0xf8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
	defer {
		unsafe { non_canon_f64.free() }
	}
	if mut bad := decode_record(cb, non_canon_f64) {
		bad.destroy()
		assert false
	} else {
		assert err.code() == err_non_canonical
		errors.destroy_error(err)
	}

	// Duplicate CBOR map key -> 30311
	dup_cbor := [u8(0xa2), 0x01, 0xf9, 0x3e, 0x00, 0x01, 0xf9, 0x3e, 0x00]
	defer {
		unsafe { dup_cbor.free() }
	}
	if mut bad_dup := decode_record(cb, dup_cbor) {
		bad_dup.destroy()
		assert false
	} else {
		assert err.code() == err_duplicate_field
		errors.destroy_error(err)
	}
}

fn test_migration_and_struct_roundtrip_and_gc_none_leaks() {
	src_specs := [
		schema.FieldSpec{
			id:          1
			name:        'id'
			kind:        .i32_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'legacy'
			kind:        .string_t
			requirement: .optional
		},
	]
	defer {
		unsafe { src_specs.free() }
	}
	dst_specs := [
		schema.FieldSpec{
			id:          1
			name:        'id'
			kind:        .i64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          3
			name:        'version'
			kind:        .u32_t
			requirement: .required
			default_val: schema.ScalarDefault{
				kind:  .u64_val
				u64_v: 99
			}
		},
	]
	defer {
		unsafe { dst_specs.free() }
	}
	mut src_s := must_schema_ptr('Mig', src_specs)
	defer {
		free_schema_ptr(mut src_s)
	}
	mut dst_s := must_schema_ptr('Mig', dst_specs)
	defer {
		free_schema_ptr(mut dst_s)
	}

	if mut bad_mig := plan_migration(src_s, dst_s, .forbid_lossy, .allow_widening) {
		bad_mig.destroy()
		assert false
	} else {
		assert err.code() == err_lossy_forbidden
		errors.destroy_error(err)
	}

	mut mig := unsafe { &Migration(vcalloc(int(sizeof(Migration)))) }
	assert mig != unsafe { nil }
	unsafe {
		*mig = plan_migration(src_s, dst_s, .allow_lossy, .allow_widening) or {
			errors.destroy_error(err)
			free(mig)
			assert false
			return
		}
	}
	assert mig.is_lossy()
	exp_drop := [u32(2)]
	defer {
		unsafe { exp_drop.free() }
	}
	assert mig.dropped_field_ids() == exp_drop

	mut old_rec := new_record_ptr(src_s) or {
		errors.destroy_error(err)
		mig.destroy()
		unsafe { free(mig) }
		assert false
		return
	}
	defer {
		old_rec.destroy()
		old_rec.destroy() // idempotent
		unsafe { free(old_rec) }
	}
	old_rec.set_i64(1, -42) or {
		errors.destroy_error(err)
		mig.destroy()
		unsafe { free(mig) }
		assert false
		return
	}
	// Overwrite string twice to verify 0 leaks under -gc none
	old_rec.set_string(2, 'first-heap-string-value') or {
		errors.destroy_error(err)
		mig.destroy()
		unsafe { free(mig) }
		assert false
		return
	}
	old_rec.set_string(2, 'second-heap-string-value') or {
		errors.destroy_error(err)
		mig.destroy()
		unsafe { free(mig) }
		assert false
		return
	}

	mut new_rec := unsafe { &Record(vcalloc(int(sizeof(Record)))) }
	assert new_rec != unsafe { nil }
	unsafe {
		*new_rec = mig.apply(old_rec) or {
			errors.destroy_error(err)
			free(new_rec)
			mig.destroy()
			free(mig)
			assert false
			return
		}
	}
	mig.destroy()
	mig.destroy() // idempotent
	unsafe { free(mig) }
	assert new_rec.get_i64(1) or { 0 } == -42
	assert new_rec.get_u64(3) or { 0 } == 99
	assert old_rec.get_string_view(2) or { '' } == 'second-heap-string-value'
	free_record_ptr(mut new_rec)

	// Struct round-trip + partial decode failure leak test
	mut st_s := unsafe { &schema.Schema(vcalloc(int(sizeof(schema.Schema)))) }
	assert st_s != unsafe { nil }
	unsafe {
		*st_s = schema.of[TestUserStruct]('TestUserStruct', schema.SchemaVersion{ major: 1 },
			.explicit_attr_only, default_schema_limits()) or {
			errors.destroy_error(err)
			free(st_s)
			assert false
			return
		}
	}
	defer {
		free_schema_ptr(mut st_s)
	}
	mut cc := compile_ptr(st_s, .protobuf_wire, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		cc.destroy()
		cc.destroy() // idempotent
		unsafe { free(cc) }
	}
	tag_bytes := [u8(1), 2, 3, 4]
	defer {
		unsafe { tag_bytes.free() }
	}
	u := TestUserStruct{
		id:     77
		name:   'alice-heap-name'
		active: true
		score:  3.25
		tag:    tag_bytes
	}
	st_wire := encode_struct(cc, u) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { st_wire.free() }
	}
	mut dec_u := decode_struct[TestUserStruct](cc, st_wire) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe {
			dec_u.name.free()
			dec_u.tag.free()
		}
	}
	assert dec_u.id == 77
	assert dec_u.name == 'alice-heap-name'
	assert dec_u.active
	assert dec_u.score == 3.25
	assert bytes.equal_bytes(dec_u.tag, tag_bytes)

	// Truncated wire after string field (field 2) to verify partial decode frees dec_u.name with 0 leaks
	trunc := st_wire[..st_wire.len - 2]
	if bad_u := decode_struct[TestUserStruct](cc, trunc) {
		unsafe {
			bad_u.name.free()
			bad_u.tag.free()
		}
		assert false
	} else {
		errors.destroy_error(err)
	}
}

fn test_encode_into_atomicity_and_protobuf_id_constraints() {
	bad_specs := [
		schema.FieldSpec{
			id:          19000
			name:        'reserved'
			kind:        .u32_t
			requirement: .required
		},
	]
	defer {
		unsafe { bad_specs.free() }
	}
	mut bad_s := must_schema_ptr('BadPbId', bad_specs)
	defer {
		free_schema_ptr(mut bad_s)
	}
	if mut bad_cc := compile(bad_s, .protobuf_wire, .canonical, .reject, default_codec_limits()) {
		bad_cc.destroy()
		assert false
	} else {
		assert err.code() == err_schema_invalid
		errors.destroy_error(err)
	}

	specs := [
		schema.FieldSpec{
			id:          1
			name:        'x'
			kind:        .u64_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s := must_schema_ptr('Atom', specs)
	defer {
		free_schema_ptr(mut s)
	}
	mut cc := compile_ptr(s, .protobuf_wire, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cc)
	}
	mut rec := new_record_ptr(s) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut rec)
	}
	rec.set_u64(1, 0x123456) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut tiny := [u8(0xaa), 0xbb]
	defer {
		unsafe { tiny.free() }
	}
	if _ := encode_record_into(cc, rec, mut tiny) {
		assert false
	} else {
		assert err.code() == err_buffer_too_small
		errors.destroy_error(err)
	}
	assert tiny[0] == 0xaa
	assert tiny[1] == 0xbb
}

fn test_canonical_out_of_order_and_nested_unknown_cbor() {
	specs := [
		schema.FieldSpec{
			id:          1
			name:        'a'
			kind:        .u32_t
			requirement: .optional
		},
		schema.FieldSpec{
			id:          2
			name:        'b'
			kind:        .u32_t
			requirement: .optional
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s := must_schema_ptr('OrderTest', specs)
	defer {
		free_schema_ptr(mut s)
	}
	mut cb_canon := compile_ptr(s, .cbor_rfc8949, .canonical, .preserve, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb_canon)
	}
	mut cb_std := compile_ptr(s, .cbor_rfc8949, .standard, .preserve, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb_std)
	}
	mut pb_canon := compile_ptr(s, .protobuf_wire, .canonical, .preserve, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut pb_canon)
	}

	// Out-of-order canonical CBOR: {2: 5, 1: 7} -> a2 02 05 01 07
	ooo_cbor := [u8(0xa2), 0x02, 0x05, 0x01, 0x07]
	defer {
		unsafe { ooo_cbor.free() }
	}
	if mut bad := decode_record(cb_canon, ooo_cbor) {
		bad.destroy()
		assert false
	} else {
		assert err.code() == err_non_canonical
		errors.destroy_error(err)
	}

	// Out-of-order canonical Protobuf: field 2 = 5, field 1 = 7 -> 10 05 08 07
	ooo_pb := [u8(0x10), 0x05, 0x08, 0x07]
	defer {
		unsafe { ooo_pb.free() }
	}
	if mut bad := decode_record(pb_canon, ooo_pb) {
		bad.destroy()
		assert false
	} else {
		assert err.code() == err_non_canonical
		errors.destroy_error(err)
	}

	// Standard preserve -> canonical re-emit: valid sorted nested unknown CBOR map
	// {1: 1, 99: {1: 10, 2: 20}} -> a2 01 01 18 63 a2 01 0a 02 14
	valid_nested := [u8(0xa2), 0x01, 0x01, 0x18, 0x63, 0xa2, 0x01, 0x0a, 0x02, 0x14]
	defer {
		unsafe { valid_nested.free() }
	}
	mut r_ok := decode_record_ptr(cb_std, valid_nested) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut r_ok)
	}
	re_ok := encode_record(cb_canon, r_ok) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { re_ok.free() }
	}
	assert bytes.equal_bytes(re_ok, valid_nested)

	// Standard preserve -> canonical re-emit: reversed-key nested unknown CBOR map
	// {1: 1, 99: {2: 20, 1: 10}} -> a2 01 01 18 63 a2 02 14 01 0a
	rev_nested := [u8(0xa2), 0x01, 0x01, 0x18, 0x63, 0xa2, 0x02, 0x14, 0x01, 0x0a]
	defer {
		unsafe { rev_nested.free() }
	}
	mut r_rev := decode_record_ptr(cb_std, rev_nested) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut r_rev)
	}
	if bad_re := encode_record(cb_canon, r_rev) {
		unsafe { bad_re.free() }
		assert false
	} else {
		assert err.code() == err_non_canonical
		errors.destroy_error(err)
	}

	// Standard preserve -> canonical re-emit: invalid UTF-8 nested text in unknown CBOR item
	// {1: 1, 99: text(0xff)} -> a2 01 01 18 63 61 ff
	bad_utf8_nested := [u8(0xa2), 0x01, 0x01, 0x18, 0x63, 0x61, 0xff]
	defer {
		unsafe { bad_utf8_nested.free() }
	}
	mut r_utf8 := decode_record_ptr(cb_std, bad_utf8_nested) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut r_utf8)
	}
	if bad_re2 := encode_record(cb_canon, r_utf8) {
		unsafe { bad_re2.free() }
		assert false
	} else {
		assert err.code() == err_invalid_utf8
		errors.destroy_error(err)
	}
}

fn test_protobuf_bitwidth_overflow_boundaries() {
	specs := [
		schema.FieldSpec{
			id:          1
			name:        's8'
			kind:        .i8_t
			requirement: .optional
		},
		schema.FieldSpec{
			id:          2
			name:        'u8f'
			kind:        .u8_t
			requirement: .optional
		},
		schema.FieldSpec{
			id:          3
			name:        's16'
			kind:        .i16_t
			requirement: .optional
		},
		schema.FieldSpec{
			id:          4
			name:        'u16f'
			kind:        .u16_t
			requirement: .optional
		},
		schema.FieldSpec{
			id:          5
			name:        's32'
			kind:        .i32_t
			requirement: .optional
		},
		schema.FieldSpec{
			id:          6
			name:        'u32f'
			kind:        .u32_t
			requirement: .optional
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s := must_schema_ptr('PbBounds', specs)
	defer {
		free_schema_ptr(mut s)
	}
	mut pb := compile_ptr(s, .protobuf_wire, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut pb)
	}

	// Each payload is one out-of-range varint for its field width
	cases := [
		[u8(0x08), 0x80, 0x02], // i8: 128
		[u8(0x08), 0x81, 0x02], // i8: -129
		[u8(0x10), 0x80, 0x02], // u8: 256
		[u8(0x18), 0x80, 0x80, 0x04], // i16: 32768
		[u8(0x18), 0x81, 0x80, 0x04], // i16: -32769
		[u8(0x20), 0x80, 0x80, 0x04], // u16: 65536
		[u8(0x28), 0x80, 0x80, 0x80, 0x80, 0x10], // i32: 2147483648
		[u8(0x28), 0x81, 0x80, 0x80, 0x80, 0x10], // i32: -2147483649
		[u8(0x30), 0x80, 0x80, 0x80, 0x80, 0x10], // u32: 4294967296
	]
	defer {
		for c_arr in cases {
			unsafe { c_arr.free() }
		}
		unsafe { cases.free() }
	}
	for wire in cases {
		if mut bad := decode_record(pb, wire) {
			bad.destroy()
			assert false
		} else {
			assert err.code() == err_corrupt_wire
			errors.destroy_error(err)
		}
	}
}

fn test_cbor_subnormal_half_precision() {
	specs := [
		schema.FieldSpec{
			id:          1
			name:        'f'
			kind:        .f64_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s := must_schema_ptr('CborSubnormal', specs)
	defer {
		free_schema_ptr(mut s)
	}
	mut cb := compile_ptr(s, .cbor_rfc8949, .canonical, .reject, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb)
	}
	mut rec := new_record_ptr(s) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut rec)
	}

	// Smallest positive half-precision subnormal: 2^-24 -> a1 01 f9 00 01
	sub_f16 := math.ldexp(1.0, -24)
	rec.set_f64(1, sub_f16) or {
		errors.destroy_error(err)
		assert false
		return
	}
	enc_f16 := encode_record(cb, rec) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { enc_f16.free() }
	}
	exp_f16 := [u8(0xa1), 0x01, 0xf9, 0x00, 0x01]
	defer {
		unsafe { exp_f16.free() }
	}
	assert bytes.equal_bytes(enc_f16, exp_f16)
	mut dec_f16 := decode_record_ptr(cb, enc_f16) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert dec_f16.get_f64(1) or { 0.0 } == sub_f16
	free_record_ptr(mut dec_f16)

	// 2^-25 is exact in binary32 (0xfa) but not binary16 (0xf9)
	sub_f32 := math.ldexp(1.0, -25)
	rec.set_f64(1, sub_f32) or {
		errors.destroy_error(err)
		assert false
		return
	}
	enc_f32 := encode_record(cb, rec) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { enc_f32.free() }
	}
	assert enc_f32.len == 7 && enc_f32[2] == 0xfa
	mut dec_f32 := decode_record_ptr(cb, enc_f32) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert dec_f32.get_f64(1) or { 0.0 } == sub_f32
	free_record_ptr(mut dec_f32)

	// 1.0 + 2^-30 requires binary64 (0xfb)
	val_f64 := 1.0 + math.ldexp(1.0, -30)
	rec.set_f64(1, val_f64) or {
		errors.destroy_error(err)
		assert false
		return
	}
	enc_f64 := encode_record(cb, rec) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { enc_f64.free() }
	}
	assert enc_f64.len == 11 && enc_f64[2] == 0xfb
	mut dec_f64 := decode_record_ptr(cb, enc_f64) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert dec_f64.get_f64(1) or { 0.0 } == val_f64
	free_record_ptr(mut dec_f64)
}

fn test_migration_mismatch_and_forbid_lossy_unknowns() {
	specs_v1 := [
		schema.FieldSpec{
			id:          1
			name:        'id'
			kind:        .u64_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs_v1.free() }
	}
	specs_other := [
		schema.FieldSpec{
			id:          1
			name:        'other_id'
			kind:        .u64_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs_other.free() }
	}
	specs_v2 := [
		schema.FieldSpec{
			id:          1
			name:        'id'
			kind:        .u64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'extra'
			kind:        .u32_t
			requirement: .optional
		},
	]
	defer {
		unsafe { specs_v2.free() }
	}
	mut s1 := must_schema_ptr('MigV1', specs_v1)
	defer {
		free_schema_ptr(mut s1)
	}
	mut s_other := must_schema_ptr('MigOther', specs_other)
	defer {
		free_schema_ptr(mut s_other)
	}
	mut s2 := must_schema_ptr('MigV2', specs_v2)
	defer {
		free_schema_ptr(mut s2)
	}

	mut mig := unsafe { &Migration(vcalloc(int(sizeof(Migration)))) }
	assert mig != unsafe { nil }
	unsafe {
		*mig = plan_migration(s1, s2, .forbid_lossy, .exact_only) or {
			errors.destroy_error(err)
			free(mig)
			assert false
			return
		}
	}
	defer {
		mig.destroy()
		unsafe { free(mig) }
	}

	// Mismatched source schema fingerprint -> err_schema_invalid, source unchanged
	mut rec_other := new_record_ptr(s_other) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut rec_other)
	}
	rec_other.set_u64(1, 555) or {
		errors.destroy_error(err)
		assert false
		return
	}
	if mut bad_mig := mig.apply(rec_other) {
		bad_mig.destroy()
		assert false
	} else {
		assert err.code() == err_schema_invalid
		errors.destroy_error(err)
	}
	assert rec_other.get_u64(1) or { 0 } == 555

	// Record carrying preserved unknown field rejected under .forbid_lossy (30313)
	mut pres := compile_ptr(s1, .cbor_rfc8949, .canonical, .preserve, default_codec_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut pres)
	}
	wire_with_unk := [u8(0xa2), 0x01, 0x07, 0x18, 0x63, 0x09]
	defer {
		unsafe { wire_with_unk.free() }
	}
	mut rec_unk := decode_record_ptr(pres, wire_with_unk) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut rec_unk)
	}
	assert rec_unk.unknown_count() == 1
	if mut bad_lossy := mig.apply(rec_unk) {
		bad_lossy.destroy()
		assert false
	} else {
		assert err.code() == err_lossy_forbidden
		errors.destroy_error(err)
	}
}

fn assert_migration_plan_error(src &schema.Schema, dst &schema.Schema, lossy LossyPolicy, evo schema.TypeEvolutionPolicy, expected int) {
	if mut plan := plan_migration(src, dst, lossy, evo) {
		plan.destroy()
		assert false
	} else {
		assert err.code() == expected
		errors.destroy_error(err)
	}
}

fn test_migration_rejects_narrowing_and_added_required_fields_without_defaults() {
	src_fields := [schema.FieldSpec{ id: 2, name: 'value', kind: .u16_t, requirement: .optional }]
	defer {
		unsafe { src_fields.free() }
	}
	mut src := must_schema_ptr('MigrationSource', src_fields)
	defer {
		free_schema_ptr(mut src)
	}

	for id in 1 .. 4 {
		// ID 2 narrows u16 to u8 (u16 values above 255 cannot be represented).
		// IDs 1 and 3 exercise additions before and after the retained field.
		mut fields := []schema.FieldSpec{cap: 2}
		if id != 2 {
			fields << src_fields[0]
		}
		fields << schema.FieldSpec{
			id:          u32(id)
			name:        'candidate'
			kind:        .u8_t
			requirement: .required
		}
		mut dst := must_schema_ptr('MigrationDestination', fields)
		defer {
			free_schema_ptr(mut dst)
			unsafe { fields.free() }
		}
		assert_migration_plan_error(src, dst, .allow_lossy, .allow_widening,
			err_incompatible_migration)
	}
	assert_migration_plan_error(src, src, .unset, .exact_only, err_invalid_policy)
	assert_migration_plan_error(src, src, .forbid_lossy, .unset, err_invalid_policy)
}

fn test_migration_defaults_widening_and_destination_size_rollback() {
	src_fields := [
		schema.FieldSpec{ id: 1, name: 'discarded', kind: .bool_t, requirement: .optional },
		schema.FieldSpec{ id: 3, name: 'label', kind: .string_t, requirement: .optional },
		schema.FieldSpec{ id: 4, name: 'data', kind: .bytes_t, requirement: .optional },
		schema.FieldSpec{ id: 5, name: 'score', kind: .f32_t, requirement: .optional },
		schema.FieldSpec{ id: 6, name: 'flag', kind: .bool_t, requirement: .optional },
	]
	dst_fields := [
		schema.FieldSpec{
			id:          2
			name:        'enabled'
			kind:        .bool_t
			requirement: .required
			default_val: schema.ScalarDefault{ kind: .bool_val, bool_v: true }
		},
		schema.FieldSpec{ id: 3, name: 'label', kind: .string_t, requirement: .optional, max_bytes: 4 },
		schema.FieldSpec{ id: 4, name: 'data', kind: .bytes_t, requirement: .optional, max_bytes: 4 },
		schema.FieldSpec{ id: 5, name: 'score', kind: .f64_t, requirement: .optional },
		schema.FieldSpec{ id: 6, name: 'flag', kind: .bool_t, requirement: .optional },
		schema.FieldSpec{
			id:          7
			name:        'rank'
			kind:        .i8_t
			requirement: .required
			default_val: schema.ScalarDefault{ kind: .i64_val, i64_v: -128 }
		},
		schema.FieldSpec{
			id:          8
			name:        'scale'
			kind:        .f32_t
			requirement: .required
			default_val: schema.ScalarDefault{ kind: .f64_val, f64_v: 0.1 }
		},
		schema.FieldSpec{ id: 9, name: 'absent', kind: .u32_t, requirement: .optional },
	]
	defer {
		unsafe {
			src_fields.free()
			dst_fields.free()
		}
	}
	mut src := must_schema_ptr('MigrationSource', src_fields)
	mut dst := must_schema_ptr('MigrationDestination', dst_fields)
	defer {
		free_schema_ptr(mut src)
		free_schema_ptr(mut dst)
	}
	assert_migration_plan_error(src, dst, .forbid_lossy, .allow_widening, err_lossy_forbidden)
	assert_migration_plan_error(src, dst, .allow_lossy, .exact_only, err_incompatible_migration)

	mut plan := unsafe { &Migration(vcalloc(int(sizeof(Migration)))) }
	assert plan != unsafe { nil }
	unsafe {
		*plan = plan_migration(src, dst, .allow_lossy, .allow_widening) or {
			errors.destroy_error(err)
			free(plan)
			assert false
			return
		}
	}
	defer {
		plan.destroy()
		unsafe { free(plan) }
	}
	assert plan.is_lossy()
	dropped := plan.dropped_field_ids()
	assert dropped.len == 1 && dropped[0] == 1
	mut old := new_record_ptr(src) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut old)
	}
	payload := [u8(0), 1, 2, 3, 255]
	defer {
		unsafe { payload.free() }
	}
	old.set_string(3, 'oversize')!
	old.set_bytes(4, payload)!
	assert_migration_size_error(plan, old)
	assert old.get_string_view(3) or { '' } == 'oversize'
	old.set_string(3, 'four')!
	assert_migration_size_error(plan, old)
	assert old.get_string_view(3) or { '' } == 'four'
	assert old.get_bytes_view(4) or { []u8{} } == payload

	old.set_bytes(4, payload[..4])!
	old.set_f64(5, 1.25)!
	old.set_bool(6, false)!
	mut migrated := unsafe { &Record(vcalloc(int(sizeof(Record)))) }
	assert migrated != unsafe { nil }
	unsafe {
		*migrated = plan.apply(old) or {
			errors.destroy_error(err)
			free(migrated)
			assert false
			return
		}
	}
	defer {
		free_record_ptr(mut migrated)
	}
	assert !migrated.has(1) && !migrated.has(9)
	assert migrated.get_bool(2) or { false }
	assert migrated.get_string_view(3) or { '' } == 'four'
	assert migrated.get_bytes_view(4) or { []u8{} } == payload[..4]
	assert migrated.get_f64(5) or { 0.0 } == 1.25
	assert !(migrated.get_bool(6) or { true })
	assert migrated.get_i64(7) or { 0 } == -128
	assert migrated.get_f64(8) or { 0.0 } == f64(f32(0.1))
}

fn assert_migration_size_error(plan &Migration, old &Record) {
	if mut migrated := plan.apply(old) {
		migrated.destroy()
		assert false
	} else {
		assert err.code() == err_limit_exceeded
		errors.destroy_error(err)
	}
}

fn test_cbor_well_formed_simple_and_unknown_element_bounds() {
	specs := [
		schema.FieldSpec{
			id:          1
			name:        'a'
			kind:        .u32_t
			requirement: .optional
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s := must_schema_ptr('CborHardening', specs)
	defer {
		free_schema_ptr(mut s)
	}
	tight_lim := codec.Limits{
		max_frame_bytes:   4096
		max_nesting_depth: 16
		max_elements:      5
		max_string_bytes:  256
	}
	mut cb_std := compile_ptr(s, .cbor_rfc8949, .standard, .ignore, tight_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb_std)
	}
	mut cb_canon := compile_ptr(s, .cbor_rfc8949, .canonical, .ignore, tight_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb_canon)
	}

	// RFC 8949 §3.3: 1-byte simple values < 32 (0xf8 0x00..0x1f) are NOT well-formed in either mode.
	bad_simples := [
		[u8(0xa1), 0x18, 99, 0xf8, 0x17],
		[u8(0xa1), 0x18, 99, 0xf8, 0x18],
		[u8(0xa1), 0x18, 99, 0xf8, 0x1f],
	]
	defer {
		for arr in bad_simples {
			unsafe { arr.free() }
		}
		unsafe { bad_simples.free() }
	}
	for wire in bad_simples {
		if mut bad_s := decode_record(cb_std, wire) {
			bad_s.destroy()
			assert false
		} else {
			assert err.code() == err_corrupt_wire
			errors.destroy_error(err)
		}
		if mut bad_c := decode_record(cb_canon, wire) {
			bad_c.destroy()
			assert false
		} else {
			assert err.code() == err_corrupt_wire
			errors.destroy_error(err)
		}
	}

	// Positive control: 0xf8 0x20 (simple(32)) is well-formed in both .standard and .canonical.
	ok_simple := [u8(0xa1), 0x18, 99, 0xf8, 0x20]
	defer {
		unsafe { ok_simple.free() }
	}
	mut r_ok_s := decode_record_ptr(cb_std, ok_simple) or {
		errors.destroy_error(err)
		assert false
		return
	}
	free_record_ptr(mut r_ok_s)
	mut r_ok_c := decode_record_ptr(cb_canon, ok_simple) or {
		errors.destroy_error(err)
		assert false
		return
	}
	free_record_ptr(mut r_ok_c)

	// Indefinite-length byte string (0x5f) and text string (0x7f) chunks must respect limits.max_elements (5).
	mut indef_bytes := []u8{cap: 32}
	defer {
		unsafe { indef_bytes.free() }
	}
	indef_bytes << u8(0xa1)
	indef_bytes << u8(0x18)
	indef_bytes << u8(99)
	indef_bytes << u8(0x5f)
	for _ in 0 .. 20 {
		indef_bytes << u8(0x40)
	}
	indef_bytes << u8(0xff)
	if mut bad_indef := decode_record(cb_std, indef_bytes) {
		bad_indef.destroy()
		assert false
	} else {
		assert err.code() == err_limit_exceeded
		errors.destroy_error(err)
	}

	mut indef_text := []u8{cap: 32}
	defer {
		unsafe { indef_text.free() }
	}
	indef_text << u8(0xa1)
	indef_text << u8(0x18)
	indef_text << u8(99)
	indef_text << u8(0x7f)
	for _ in 0 .. 20 {
		indef_text << u8(0x60)
	}
	indef_text << u8(0xff)
	if mut bad_text := decode_record(cb_std, indef_text) {
		bad_text.destroy()
		assert false
	} else {
		assert err.code() == err_limit_exceeded
		errors.destroy_error(err)
	}

	// Positive control: 1 unknown 4-element array = 5 items (exact limit 5 -> accepted).
	exact_5 := [u8(0xa1), 0x18, 99, 0x84, 0x01, 0x02, 0x03, 0x04]
	defer {
		unsafe { exact_5.free() }
	}
	mut r_exact := decode_record_ptr(cb_std, exact_5) or {
		errors.destroy_error(err)
		assert false
		return
	}
	free_record_ptr(mut r_exact)

	// Cumulative nested items across multiple unknown fields must respect limits.max_elements (5).
	two_unk_8 := [
		u8(0xa2),
		0x18,
		97,
		0x83,
		0x01,
		0x02,
		0x03,
		0x18,
		98,
		0x83,
		0x01,
		0x02,
		0x03,
	]
	defer {
		unsafe { two_unk_8.free() }
	}
	if mut bad_multi := decode_record(cb_std, two_unk_8) {
		bad_multi.destroy()
		assert false
	} else {
		assert err.code() == err_limit_exceeded
		errors.destroy_error(err)
	}

	// Encode/decode parity: decode preserved record under loose limit (max_elements=16),
	// then re-encode under tight limit (max_elements=5) must reject in BOTH .canonical and .standard.
	loose_lim := codec.Limits{
		max_frame_bytes:   4096
		max_nesting_depth: 16
		max_elements:      16
		max_string_bytes:  256
	}
	mut cb_loose_pres := compile_ptr(s, .cbor_rfc8949, .canonical, .preserve, loose_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb_loose_pres)
	}
	mut rec_pres := decode_record_ptr(cb_loose_pres, two_unk_8) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_record_ptr(mut rec_pres)
	}
	mut cb_tight_canon := compile_ptr(s, .cbor_rfc8949, .canonical, .preserve, tight_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb_tight_canon)
	}
	mut cb_tight_std := compile_ptr(s, .cbor_rfc8949, .standard, .preserve, tight_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		free_compiled_ptr(mut cb_tight_std)
	}
	if bad_enc_c := encode_record(cb_tight_canon, rec_pres) {
		unsafe { bad_enc_c.free() }
		assert false
	} else {
		assert err.code() == err_limit_exceeded
		errors.destroy_error(err)
	}
	if bad_enc_s := encode_record(cb_tight_std, rec_pres) {
		unsafe { bad_enc_s.free() }
		assert false
	} else {
		assert err.code() == err_limit_exceeded
		errors.destroy_error(err)
	}
}
