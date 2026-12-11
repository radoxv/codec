module schema

import base.errors
import base.validate

struct ReflectReading {
	sensor_id u64  @[FieldId: 10]
	reading   f64  @[schema.FieldId: 20]
	active    bool @[FieldId: 30; optional]
}

struct ReflectMissingId {
	a u32
}

struct ReflectUnsupportedMap {
	m map[string]int @[FieldId: 1]
}

struct ReflectDeclOrder {
	first  i32
	second string
	third  []u8
}

fn default_limits() SchemaLimits {
	return SchemaLimits{
		max_fields:     32
		max_name_bytes: 64
	}
}

fn must_new_schema(name string, ver SchemaVersion, fields []FieldSpec, lim SchemaLimits) Schema {
	return new_schema(name, ver, fields, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		panic('unexpected new_schema failure')
	}
}

fn test_fingerprint_golden_and_permutation_invariance() {
	lim := default_limits()
	ver := SchemaVersion{
		major: 1
		minor: 0
		patch: 0
	}
	f1 := FieldSpec{
		id:          1
		name:        'sensor_id'
		kind:        .u64_t
		requirement: .required
	}
	f2 := FieldSpec{
		id:          2
		name:        'reading'
		kind:        .f64_t
		requirement: .required
	}
	specs1 := [f1, f2]
	defer {
		unsafe { specs1.free() }
	}
	specs2 := [f2, f1]
	defer {
		unsafe { specs2.free() }
	}
	mut s1 := must_new_schema('Reading', ver, specs1, lim)
	defer {
		s1.destroy()
	}
	mut s2 := must_new_schema('Reading', ver, specs2, lim)
	defer {
		s2.destroy()
	}
	hex1 := s1.fingerprint_hex() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		unsafe { hex1.free() }
	}
	hex2 := s2.fingerprint_hex() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		unsafe { hex2.free() }
	}
	assert hex1 == '9c1d09811583de15f566109b28ae7c272a1e478be3c2064c5c942f63df1e88d1'
	assert hex1 == hex2
	u64_fp := s1.fingerprint_u64() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert u64_fp == u64(1575841048008662428)

	mut hex_buf := []u8{len: 64}
	defer {
		unsafe { hex_buf.free() }
	}
	n := s1.fingerprint_hex_into(mut hex_buf) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert n == 64
	hex_from_buf := unsafe { hex_buf.bytestr() }
	defer {
		unsafe { hex_from_buf.free() }
	}
	assert hex_from_buf == hex1
}

fn test_fingerprint_sha256_block_boundaries() {
	lim := default_limits()
	ver := SchemaVersion{
		major: 1
		minor: 0
		patch: 0
	}
	empty_fields := []FieldSpec{}

	// 55-byte canonical preimage: 23 (domain) + 4 + 12 (name) + 12 (ver) + 4 (count=0) = 55
	mut s55 := must_new_schema('Schema55Byte', ver, empty_fields, lim)
	defer {
		s55.destroy()
	}
	h55 := s55.fingerprint_hex() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		unsafe { h55.free() }
	}
	assert h55 == 'b6568d1a890d18a728b6c64e187248ec34eddd0f6dd5c7074e474e07df02b424'

	// 56-byte canonical preimage: forces 2-block SHA-256 padding
	mut s56 := must_new_schema('Schema56Bytes', ver, empty_fields, lim)
	defer {
		s56.destroy()
	}
	h56 := s56.fingerprint_hex() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		unsafe { h56.free() }
	}
	assert h56 == '9916189351104a32ac25f8948bd5f81806db980296116bc7ee954ebfa2a52fa4'

	// 64-byte canonical preimage: exact 1-block boundary
	mut s64 := must_new_schema('Schema64BytesPreimage', ver, empty_fields, lim)
	defer {
		s64.destroy()
	}
	h64 := s64.fingerprint_hex() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		unsafe { h64.free() }
	}
	assert h64 == 'c9a7045bef551d5ba84c9e9a82eccc0d90424a1106955f03614a2993ed3c7dae'

	// 128-byte canonical preimage: exact 2-block boundary
	f128 := [
		FieldSpec{
			id:          1
			name:        'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff'
			kind:        .bool_t
			requirement: .required
		},
	]
	defer {
		unsafe { f128.free() }
	}
	mut s128 := must_new_schema('S128', ver, f128, lim)
	defer {
		s128.destroy()
	}
	h128 := s128.fingerprint_hex() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		unsafe { h128.free() }
	}
	assert h128 == '95afb29024ad2f4cfa1404efdc5d6c54ac967d61efb9676edcb7cda0342423b0'
}

fn test_reflect_of_struct_explicit_and_decl_order() {
	lim := default_limits()
	ver := SchemaVersion{
		major: 1
		minor: 0
		patch: 0
	}
	mut s := of[ReflectReading]('ReflectReading', ver, .explicit_attr_only, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		s.destroy()
	}
	assert s.is_valid()
	assert s.name() == 'ReflectReading'
	assert s.field_count() == 3
	v0 := s.field_at(0) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	v1 := s.field_at(1) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	v2 := s.field_at(2) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert v0.id == 10 && v0.name == 'sensor_id' && v0.kind == .u64_t && v0.requirement == .required
	assert v1.id == 20 && v1.name == 'reading' && v1.kind == .f64_t && v1.requirement == .required
	assert v2.id == 30 && v2.name == 'active' && v2.kind == .bool_t && v2.requirement == .optional

	if _ := of[ReflectMissingId]('Missing', ver, .explicit_attr_only, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_field
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	if _ := of[ReflectUnsupportedMap]('BadMap', ver, .explicit_attr_only, lim) {
		assert false
	} else {
		assert err.code() == err_unsupported_type
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	mut s_decl := of[ReflectDeclOrder]('DeclOrder', ver, .declaration_order_1based, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		s_decl.destroy()
	}
	assert s_decl.field_count() == 3
	d0 := s_decl.field_by_id(1) or {
		assert false
		return
	}
	d1 := s_decl.field_by_id(2) or {
		assert false
		return
	}
	d2 := s_decl.field_by_id(3) or {
		assert false
		return
	}
	assert d0.name == 'first' && d0.kind == .i32_t
	assert d1.name == 'second' && d1.kind == .string_t
	assert d2.name == 'third' && d2.kind == .bytes_t
}

fn expect_new_schema_err(name string, ver SchemaVersion, fields []FieldSpec, lim SchemaLimits, expected_code int) {
	if _ := new_schema(name, ver, fields, lim) {
		assert false
	} else {
		assert err.code() == expected_code
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn test_validation_rejections_and_defaults() {
	lim := default_limits()
	ver := SchemaVersion{
		major: 1
		minor: 0
		patch: 0
	}
	// Zero ID
	zero_specs := [
		FieldSpec{
			id:          0
			name:        'a'
			kind:        .u32_t
			requirement: .required
		},
	]
	defer {
		unsafe { zero_specs.free() }
	}
	expect_new_schema_err('S', ver, zero_specs, lim, err_invalid_field)
	// Duplicate ID
	dup_id_specs := [
		FieldSpec{
			id:          1
			name:        'a'
			kind:        .u32_t
			requirement: .required
		},
		FieldSpec{
			id:          1
			name:        'b'
			kind:        .u32_t
			requirement: .required
		},
	]
	defer {
		unsafe { dup_id_specs.free() }
	}
	expect_new_schema_err('S', ver, dup_id_specs, lim, err_duplicate_id)
	// Duplicate name
	dup_name_specs := [
		FieldSpec{
			id:          1
			name:        'a'
			kind:        .u32_t
			requirement: .required
		},
		FieldSpec{
			id:          2
			name:        'a'
			kind:        .u32_t
			requirement: .required
		},
	]
	defer {
		unsafe { dup_name_specs.free() }
	}
	expect_new_schema_err('S', ver, dup_name_specs, lim, err_duplicate_name)
	// Zero version
	one_spec := [
		FieldSpec{
			id:          1
			name:        'a'
			kind:        .u32_t
			requirement: .required
		},
	]
	defer {
		unsafe { one_spec.free() }
	}
	expect_new_schema_err('S', SchemaVersion{}, one_spec, lim, err_invalid_version)
	// Zero limits
	empty_specs := []FieldSpec{}
	expect_new_schema_err('S', ver, empty_specs, SchemaLimits{}, err_invalid_limits)
	// max_bytes on scalar
	maxb_specs := [
		FieldSpec{
			id:          1
			name:        'a'
			kind:        .u32_t
			requirement: .required
			max_bytes:   16
		},
	]
	defer {
		unsafe { maxb_specs.free() }
	}
	expect_new_schema_err('S', ver, maxb_specs, lim, err_invalid_field)
	// i8 out of range default
	i8_bad_specs := [
		FieldSpec{
			id:          1
			name:        'a'
			kind:        .i8_t
			requirement: .required
			default_val: ScalarDefault{
				kind:  .i64_val
				i64_v: 200
			}
		},
	]
	defer {
		unsafe { i8_bad_specs.free() }
	}
	expect_new_schema_err('S', ver, i8_bad_specs, lim, err_invalid_field)
	// NaN float default
	nan_bits := u64(0x7ff8000000000000)
	mut nan := f64(0.0)
	unsafe {
		vmemcpy(&nan, &nan_bits, 8)
	}
	nan_specs := [
		FieldSpec{
			id:          1
			name:        'a'
			kind:        .f64_t
			requirement: .required
			default_val: ScalarDefault{
				kind:  .f64_val
				f64_v: nan
			}
		},
	]
	defer {
		unsafe { nan_specs.free() }
	}
	expect_new_schema_err('S', ver, nan_specs, lim, err_invalid_field)
	// -0.0 vs +0.0 normalized fingerprint
	neg_zero_specs := [
		FieldSpec{
			id:          1
			name:        'x'
			kind:        .f64_t
			requirement: .required
			default_val: ScalarDefault{
				kind:  .f64_val
				f64_v: -0.0
			}
		},
	]
	defer {
		unsafe { neg_zero_specs.free() }
	}
	pos_zero_specs := [
		FieldSpec{
			id:          1
			name:        'x'
			kind:        .f64_t
			requirement: .required
			default_val: ScalarDefault{
				kind:  .f64_val
				f64_v: 0.0
			}
		},
	]
	defer {
		unsafe { pos_zero_specs.free() }
	}
	mut sz_neg := must_new_schema('Z', ver, neg_zero_specs, lim)
	defer {
		sz_neg.destroy()
	}
	mut sz_pos := must_new_schema('Z', ver, pos_zero_specs, lim)
	defer {
		sz_pos.destroy()
	}
	fp_neg := sz_neg.fingerprint() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	fp_pos := sz_pos.fingerprint() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert fp_neg == fp_pos

	// Uninitialized schema fails closed
	uninit := Schema{}
	assert !uninit.is_valid()
	if _ := uninit.field('a') {
		assert false
	}
	if _ := uninit.field_by_id(1) {
		assert false
	}
	if _ := uninit.fingerprint() {
		assert false
	} else {
		assert err.code() == err_uninitialized
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn test_compatibility_and_diff_and_validate_report() {
	lim := default_limits()
	v1 := SchemaVersion{
		major: 1
	}
	v2 := SchemaVersion{
		major: 2
	}
	old_specs := [
		FieldSpec{
			id:          1
			name:        'id'
			kind:        .i32_t
			requirement: .required
		},
		FieldSpec{
			id:          2
			name:        'tag'
			kind:        .string_t
			requirement: .optional
			max_bytes:   64
		},
	]
	defer {
		unsafe { old_specs.free() }
	}
	mut old_s := must_new_schema('Msg', v1, old_specs, lim)
	defer {
		old_s.destroy()
	}
	// New required without default -> backward incompatible
	new_req_specs := [
		FieldSpec{
			id:          1
			name:        'id'
			kind:        .i32_t
			requirement: .required
		},
		FieldSpec{
			id:          2
			name:        'tag'
			kind:        .string_t
			requirement: .optional
			max_bytes:   64
		},
		FieldSpec{
			id:          3
			name:        'extra'
			kind:        .u32_t
			requirement: .required
		},
	]
	defer {
		unsafe { new_req_specs.free() }
	}
	mut new_req := must_new_schema('Msg', v2, new_req_specs, lim)
	defer {
		new_req.destroy()
	}
	mut rep_req := new_req.compatible(&old_s, .backward, .exact_only) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		rep_req.destroy()
	}
	assert !rep_req.is_compatible()
	assert rep_req.issue_count() == 1

	// New optional or defaulted -> backward compatible
	new_opt_specs := [
		FieldSpec{
			id:          1
			name:        'id'
			kind:        .i32_t
			requirement: .required
		},
		FieldSpec{
			id:          2
			name:        'tag'
			kind:        .string_t
			requirement: .optional
			max_bytes:   64
		},
		FieldSpec{
			id:          3
			name:        'extra_opt'
			kind:        .u32_t
			requirement: .optional
		},
		FieldSpec{
			id:          4
			name:        'extra_def'
			kind:        .u32_t
			requirement: .required
			default_val: ScalarDefault{
				kind:  .u64_val
				u64_v: 7
			}
		},
	]
	defer {
		unsafe { new_opt_specs.free() }
	}
	mut new_opt := must_new_schema('Msg', v2, new_opt_specs, lim)
	defer {
		new_opt.destroy()
	}
	mut rep_opt := new_opt.compatible(&old_s, .backward, .exact_only) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		rep_opt.destroy()
	}
	assert rep_opt.is_compatible()

	// Forward compat rejects removing required field
	new_drop_specs := [
		FieldSpec{
			id:          2
			name:        'tag'
			kind:        .string_t
			requirement: .optional
			max_bytes:   64
		},
	]
	defer {
		unsafe { new_drop_specs.free() }
	}
	mut new_drop := must_new_schema('Msg', v2, new_drop_specs, lim)
	defer {
		new_drop.destroy()
	}
	mut rep_drop := new_drop.compatible(&old_s, .forward, .exact_only) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		rep_drop.destroy()
	}
	assert !rep_drop.is_compatible()
	assert rep_drop.issue_count() == 1

	// Widening: backward allowed, forward rejected, full rejected
	new_wide_specs := [
		FieldSpec{
			id:          1
			name:        'id'
			kind:        .i64_t
			requirement: .required
		},
		FieldSpec{
			id:          2
			name:        'tag'
			kind:        .string_t
			requirement: .optional
			max_bytes:   64
		},
	]
	defer {
		unsafe { new_wide_specs.free() }
	}
	mut new_wide := must_new_schema('Msg', v2, new_wide_specs, lim)
	defer {
		new_wide.destroy()
	}
	mut rep_wb := new_wide.compatible(&old_s, .backward, .allow_widening) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		rep_wb.destroy()
	}
	assert rep_wb.is_compatible()
	mut rep_wf := new_wide.compatible(&old_s, .forward, .allow_widening) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		rep_wf.destroy()
	}
	assert !rep_wf.is_compatible()
	mut rep_wfull := new_wide.compatible(&old_s, .full, .allow_widening) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		rep_wfull.destroy()
	}
	assert !rep_wfull.is_compatible()

	// Diff & validate_schema_report
	new_diff_specs := [
		FieldSpec{
			id:          1
			name:        'id'
			kind:        .i64_t
			requirement: .required
		},
		FieldSpec{
			id:          3
			name:        'added'
			kind:        .bool_t
			requirement: .optional
		},
	]
	defer {
		unsafe { new_diff_specs.free() }
	}
	mut new_diff_s := must_new_schema('Msg', v2, new_diff_specs, lim)
	defer {
		new_diff_s.destroy()
	}
	mut d := new_diff_s.diff(&old_s) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		d.destroy()
	}
	assert !d.is_empty()
	assert d.added_ids().len == 1 && d.added_ids()[0] == 3
	assert d.removed_ids().len == 1 && d.removed_ids()[0] == 2
	assert d.changed_ids().len == 1 && d.changed_ids()[0] == 1

	mut vrep := validate.new_report(16) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		vrep.destroy()
	}
	validate_schema_report(&new_diff_s, mut vrep) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert vrep.is_valid()
	assert vrep.len() == 0
}

fn check_compat_bool(new_s &Schema, old_s &Schema, dir CompatibilityDirection, expected bool) {
	mut rep := new_s.compatible(old_s, dir, .exact_only) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		rep.destroy()
	}
	assert rep.is_compatible() == expected
}

fn test_compatibility_max_bytes_and_deprecated_to_required() {
	lim := default_limits()
	v1 := SchemaVersion{
		major: 1
	}
	v2 := SchemaVersion{
		major: 1
		minor: 1
	}
	f_unbounded := [
		FieldSpec{
			id:          1
			name:        's'
			kind:        .string_t
			requirement: .optional
			max_bytes:   0
		},
	]
	defer {
		unsafe { f_unbounded.free() }
	}
	f_64 := [
		FieldSpec{
			id:          1
			name:        's'
			kind:        .string_t
			requirement: .optional
			max_bytes:   64
		},
	]
	defer {
		unsafe { f_64.free() }
	}
	f_32 := [
		FieldSpec{
			id:          1
			name:        's'
			kind:        .string_t
			requirement: .optional
			max_bytes:   32
		},
	]
	defer {
		unsafe { f_32.free() }
	}
	mut s_0 := must_new_schema('M', v1, f_unbounded, lim)
	defer {
		s_0.destroy()
	}
	mut s_64 := must_new_schema('M', v2, f_64, lim)
	defer {
		s_64.destroy()
	}
	mut s_32 := must_new_schema('M', v2, f_32, lim)
	defer {
		s_32.destroy()
	}

	// max_bytes: 0 -> 64 (backward: false, forward: true)
	check_compat_bool(&s_64, &s_0, .backward, false)
	check_compat_bool(&s_64, &s_0, .forward, true)
	// max_bytes: 64 -> 0 (backward: true, forward: false)
	check_compat_bool(&s_0, &s_64, .backward, true)
	check_compat_bool(&s_0, &s_64, .forward, false)
	// max_bytes: 64 -> 64 (backward: true, forward: true)
	check_compat_bool(&s_64, &s_64, .backward, true)
	check_compat_bool(&s_64, &s_64, .forward, true)
	// max_bytes: 64 -> 32 (backward: false, forward: true)
	check_compat_bool(&s_32, &s_64, .backward, false)
	check_compat_bool(&s_32, &s_64, .forward, true)
	// max_bytes: 32 -> 64 (backward: true, forward: false)
	check_compat_bool(&s_64, &s_32, .backward, true)
	check_compat_bool(&s_64, &s_32, .forward, false)

	// .deprecated -> .required (without default vs with default)
	f_dep := [
		FieldSpec{
			id:          1
			name:        'x'
			kind:        .i32_t
			requirement: .deprecated
		},
	]
	defer {
		unsafe { f_dep.free() }
	}
	f_req_nodef := [
		FieldSpec{
			id:          1
			name:        'x'
			kind:        .i32_t
			requirement: .required
		},
	]
	defer {
		unsafe { f_req_nodef.free() }
	}
	f_req_def := [
		FieldSpec{
			id:          1
			name:        'x'
			kind:        .i32_t
			requirement: .required
			default_val: ScalarDefault{
				kind:  .i64_val
				i64_v: 7
			}
		},
	]
	defer {
		unsafe { f_req_def.free() }
	}
	mut s_dep := must_new_schema('D', v1, f_dep, lim)
	defer {
		s_dep.destroy()
	}
	mut s_req_nodef := must_new_schema('D', v2, f_req_nodef, lim)
	defer {
		s_req_nodef.destroy()
	}
	mut s_req_def := must_new_schema('D', v2, f_req_def, lim)
	defer {
		s_req_def.destroy()
	}

	// .deprecated -> .required without default: backward false, forward true
	check_compat_bool(&s_req_nodef, &s_dep, .backward, false)
	check_compat_bool(&s_req_nodef, &s_dep, .forward, true)
	// .deprecated -> .required with ScalarDefault: backward true, forward true
	check_compat_bool(&s_req_def, &s_dep, .backward, true)
	check_compat_bool(&s_req_def, &s_dep, .forward, true)
}

fn concurrent_reader_worker(s &Schema, expected_fp [32]u8) int {
	for _ in 0 .. 200 {
		fp := s.fingerprint() or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			return 1
		}
		if fp != expected_fp {
			return 2
		}
		f1 := s.field('sensor_id') or { return 3 }
		if f1.id != 1 {
			return 4
		}
		f2 := s.field_by_id(2) or { return 5 }
		if f2.name != 'reading' {
			return 6
		}
		mut rep := s.compatible(s, .full, .exact_only) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			return 7
		}
		ok := rep.is_compatible()
		rep.destroy()
		if !ok {
			return 8
		}
	}
	return 0
}

fn test_concurrent_immutable_readers() {
	lim := default_limits()
	ver := SchemaVersion{
		major: 1
	}
	specs := [
		FieldSpec{
			id:          1
			name:        'sensor_id'
			kind:        .u64_t
			requirement: .required
		},
		FieldSpec{
			id:          2
			name:        'reading'
			kind:        .f64_t
			requirement: .required
		},
	]
	defer {
		unsafe { specs.free() }
	}
	mut s_ptr := unsafe { &Schema(vcalloc(int(sizeof(Schema)))) }
	assert s_ptr != unsafe { nil }
	unsafe {
		*s_ptr = must_new_schema('Reading', ver, specs, lim)
	}
	defer {
		s_ptr.destroy()
		unsafe { free(s_ptr) }
	}
	expected_fp := s_ptr.fingerprint() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut threads := []thread int{cap: 4}
	defer {
		unsafe { threads.free() }
	}
	for _ in 0 .. 4 {
		threads << spawn concurrent_reader_worker(s_ptr, expected_fp)
	}
	for t in threads {
		rc := t.wait()
		assert rc == 0
	}
}
