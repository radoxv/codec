module json

import base.errors
import codec.schema
import math

fn default_test_limits() JsonLimits {
	return JsonLimits{
		max_bytes:        65536
		max_depth:        32
		max_tokens:       4096
		max_string_bytes: 4096
		max_members:      256
	}
}

fn token_kind_name(k TokenKind) string {
	match k {
		.unset { return 'unset' }
		.object_start { return 'object_start' }
		.object_end { return 'object_end' }
		.array_start { return 'array_start' }
		.array_end { return 'array_end' }
		.key_name { return 'key_name' }
		.string_lit { return 'string_lit' }
		.number_lit { return 'number_lit' }
		.bool_true { return 'bool_true' }
		.bool_false { return 'bool_false' }
		.null_lit { return 'null_lit' }
	}
}

fn test_tokenizer_9_tokens_and_eof() {
	lim := default_test_limits()
	raw := '{"a":1,"b":[true,null]}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut tok := new_tokenizer(raw, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	expected := ['object_start', 'key_name', 'number_lit', 'key_name', 'array_start', 'bool_true',
		'null_lit', 'array_end', 'object_end']
	defer {
		unsafe { (&array(&expected)).free() }
	}
	mut count := 0
	for {
		t, ok := tok.next() or {
			errors.destroy_error(err)
			assert false
			return
		}
		if !ok {
			break
		}
		assert count < expected.len
		assert token_kind_name(t.kind) == expected[count]
		count++
	}
	assert count == 9
	// Calling next() again after EOF continues to return (Token{}, false).
	t_eof, ok_eof := tok.next() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert !ok_eof
	assert t_eof.kind == .unset
}

fn test_limits_and_policies_validation() {
	bad_lim := JsonLimits{}
	if _ := bad_lim.validate() {
		assert false
	} else {
		assert err.code() == err_invalid_limits
		errors.destroy_error(err)
	}
	raw := '{}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	lim := default_test_limits()
	if _ := parse(raw, lim, .unset) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
	}
	mut doc := parse(raw, lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	if _ := decode[int](raw, lim, .reject, .unset) {
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
	}
}

fn test_bom_and_invalid_utf8_rejected() {
	lim := default_test_limits()
	bom := [u8(0xef), 0xbb, 0xbf, `{`, `}`]
	defer {
		unsafe { bom.free() }
	}
	if _ := new_tokenizer(bom, lim) {
		assert false
	} else {
		assert err.code() == err_bom_rejected
		errors.destroy_error(err)
	}
	bad_utf8 := [u8(`"`), 192, 175, `"`]
	defer {
		unsafe { bad_utf8.free() }
	}
	if _ := new_tokenizer(bad_utf8, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_utf8
		errors.destroy_error(err)
	}
}

fn test_surrogates_and_unescaping() {
	lim := default_test_limits()
	for bad in ['"\\uD800"', '"\\uDC00"', '"\\uDC00\\uD800"', '"\\uD800a"'] {
		b := bad.bytes()
		if _ := parse(b, lim, .reject) {
			unsafe { b.free() }
			assert false
		} else {
			assert err.code() == err_invalid_surrogate
			errors.destroy_error(err)
		}
		unsafe { b.free() }
	}
	bad_esc := '"\\x41"'.bytes()
	defer {
		unsafe { bad_esc.free() }
	}
	if _ := parse(bad_esc, lim, .reject) {
		assert false
	} else {
		assert err.code() == err_invalid_escape
		errors.destroy_error(err)
	}
	ctrl := [u8(`"`), 0x01, `"`]
	defer {
		unsafe { ctrl.free() }
	}
	if _ := parse(ctrl, lim, .reject) {
		assert false
	} else {
		assert err.code() == err_syntax
		errors.destroy_error(err)
	}

	emoji := '"\\uD83D\\uDE00"'.bytes()
	defer {
		unsafe { emoji.free() }
	}
	mut doc := parse(emoji, lim, .reject) or {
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
	mut out := []u8{len: 8}
	defer {
		unsafe { out.free() }
	}
	n := root.unescape_string_into(mut out) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert n == 4
	assert out[0] == 0xf0 && out[1] == 0x9f && out[2] == 0x98 && out[3] == 0x80
	s := root.as_string() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		if s.len > 0 {
			unsafe { s.free() }
		}
	}
	assert s == '😀'
}

fn test_depth_boundary_and_tokenizer_error_atomicity() {
	lim := JsonLimits{
		max_bytes:        4096
		max_depth:        4
		max_tokens:       256
		max_string_bytes: 256
		max_members:      64
	}
	ok4 := '[[[[1]]]]'.bytes()
	defer {
		unsafe { ok4.free() }
	}
	mut doc4 := parse(ok4, lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	doc4.destroy()

	bad5 := '[[[[[1]]]]]'.bytes()
	defer {
		unsafe { bad5.free() }
	}
	if _ := parse(bad5, lim, .reject) {
		assert false
	} else {
		assert err.code() == err_depth_exceeded
		errors.destroy_error(err)
	}

	// Error atomicity on Tokenizer.next()
	err_input := '[1, +2]'.bytes()
	defer {
		unsafe { err_input.free() }
	}
	mut t := new_tokenizer(err_input, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	_, _ = t.next() or {
		errors.destroy_error(err)
		assert false
		return
	}
	_, _ = t.next() or {
		errors.destroy_error(err)
		assert false
		return
	}
	pos_before := t.pos
	depth_before := t.depth
	if _, _ := t.next() {
		assert false
	} else {
		assert err.code() == err_invalid_number
		errors.destroy_error(err)
	}
	assert t.pos == pos_before
	assert t.depth == depth_before
}

fn test_duplicate_decoded_key_policies() {
	lim := default_test_limits()
	raw := '{"\\u0061":1,"a":2}'.bytes()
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
	a_view := root.get('a') or {
		assert false
		return
	}
	val := a_view.as_i64() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert val == 2
}

fn test_numeric_boundaries_and_strict_grammar() {
	lim := default_test_limits()
	for bad_num in ['+1', '01', '-01', '1.', '.5', '1e', '1e+', '-'] {
		b := bad_num.bytes()
		if _ := parse(b, lim, .reject) {
			unsafe { b.free() }
			assert false
		} else {
			assert err.code() == err_invalid_number
			errors.destroy_error(err)
		}
		unsafe { b.free() }
	}

	raw := '{"u64_only":9223372036854775808,"min_i":-9223372036854775808,"huge":1e309,"neg_zero":-0}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := parse(raw, lim, .reject) or {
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
	u64_v := root.get('u64_only') or {
		assert false
		return
	}
	assert (u64_v.as_u64() or {
		errors.destroy_error(err)
		assert false
		return
	}) == u64(9223372036854775808)
	if _ := u64_v.as_i64() {
		assert false
	} else {
		assert err.code() == err_invalid_number
		errors.destroy_error(err)
	}

	min_v := root.get('min_i') or {
		assert false
		return
	}
	assert (min_v.as_i64() or {
		errors.destroy_error(err)
		assert false
		return
	}) == i64(-9223372036854775807 - 1)

	huge_v := root.get('huge') or {
		assert false
		return
	}
	if _ := huge_v.as_f64() {
		assert false
	} else {
		assert err.code() == err_non_finite_float
		errors.destroy_error(err)
	}

	nz_v := root.get('neg_zero') or {
		assert false
		return
	}
	assert (nz_v.as_i64() or {
		errors.destroy_error(err)
		assert false
		return
	}) == 0
}

struct SensorReading {
	sensor_id u64
	reading   f64
	label     string
	active    bool
}

fn test_typed_decode_and_schema_validation() {
	lim := default_test_limits()
	raw := '{"sensor_id":42,"reading":19.5,"label":"ok","active":true}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	rec := decode[SensorReading](raw, lim, .reject, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		if rec.label.len > 0 {
			unsafe { rec.label.free() }
		}
	}
	assert rec.sensor_id == 42
	assert rec.reading == 19.5
	assert rec.label == 'ok'
	assert rec.active

	// Partial decode error must free already-allocated string field without leaking
	partial_bad := '{"sensor_id":42,"reading":19.5,"label":"allocated_then_freed","active":"not_bool"}'.bytes()
	defer {
		unsafe { partial_bad.free() }
	}
	if _ := decode[SensorReading](partial_bad, lim, .reject, .reject) {
		assert false
	} else {
		assert err.code() == err_type_mismatch
		errors.destroy_error(err)
	}

	// Schema validation
	specs := [
		schema.FieldSpec{
			id:          1
			name:        'sensor_id'
			kind:        .u64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'reading'
			kind:        .f64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          3
			name:        'label'
			kind:        .string_t
			requirement: .optional
			max_bytes:   8
		},
		schema.FieldSpec{
			id:          4
			name:        'active'
			kind:        .bool_t
			requirement: .optional
		},
	]
	defer {
		unsafe { specs.free() }
	}
	slim := schema.SchemaLimits{
		max_fields:     16
		max_name_bytes: 64
	}
	mut s := schema.new_schema('SensorReading', schema.SchemaVersion{ major: 1 }, specs, slim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		s.destroy()
	}
	mut doc := parse(raw, lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	validate_against_schema(&doc, &s, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
}

fn assert_json_schema_result(s &schema.Schema, raw string, policy UnknownFieldPolicy, expected int) {
	input := raw.bytes()
	defer {
		unsafe { input.free() }
	}
	mut doc := parse(input, default_test_limits(), .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	if _ := validate_against_schema(&doc, s, policy) {
		assert expected == 0, raw
	} else {
		assert err.code() == expected, raw
		errors.destroy_error(err)
	}
}

fn test_schema_validation_scalar_boundaries_and_shape_errors() {
	fields := [
		schema.FieldSpec{ id: 1, name: 'flag', kind: .bool_t, requirement: .required },
		schema.FieldSpec{ id: 2, name: 'i8', kind: .i8_t, requirement: .optional },
		schema.FieldSpec{ id: 3, name: 'i16', kind: .i16_t, requirement: .optional },
		schema.FieldSpec{ id: 4, name: 'i32', kind: .i32_t, requirement: .optional },
		schema.FieldSpec{ id: 5, name: 'i64', kind: .i64_t, requirement: .optional },
		schema.FieldSpec{ id: 6, name: 'u8', kind: .u8_t, requirement: .optional },
		schema.FieldSpec{ id: 7, name: 'u16', kind: .u16_t, requirement: .optional },
		schema.FieldSpec{ id: 8, name: 'u32', kind: .u32_t, requirement: .optional },
		schema.FieldSpec{ id: 9, name: 'u64', kind: .u64_t, requirement: .optional },
		schema.FieldSpec{ id: 10, name: 'f32', kind: .f32_t, requirement: .optional },
		schema.FieldSpec{ id: 11, name: 'text', kind: .string_t, requirement: .optional, max_bytes: 4 },
	]
	defer {
		unsafe { fields.free() }
	}
	mut s := schema.new_schema('Boundaries', schema.SchemaVersion{ major: 1 }, fields,
		schema.SchemaLimits{ max_fields: 16, max_name_bytes: 64 }) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		s.destroy()
	}
	assert_json_schema_result(&s, r'{"flag":true,"i8":-128,"i16":-32768,"i32":-2147483648,"i64":-9223372036854775808,"text":"\uD83D\uDE00"}',
		.reject, 0)
	assert_json_schema_result(&s, '{"flag":false,"i8":127,"i16":32767,"i32":2147483647,"u8":255,"u16":65535,"u32":4294967295,"u64":18446744073709551615,"f32":3.4028234663852886e38}',
		.reject, 0)
	int_overflow := ['"i8":128', '"i8":-129', '"i16":32768', '"i16":-32769', '"i32":2147483648',
		'"i32":-2147483649', '"i64":-9223372036854775809', '"u8":256', '"u16":65536', '"u32":4294967296',
		'"u64":18446744073709551616']!
	for entry in int_overflow {
		raw := '{"flag":true,${entry}}'
		defer {
			unsafe { raw.free() }
		}
		assert_json_schema_result(&s, raw, .reject, err_invalid_number)
	}
	assert_json_schema_result(&s, '{"flag":true,"f32":3.5e38}', .reject, err_non_finite_float)
	assert_json_schema_result(&s, r'{"flag":true,"text":"\uD83D\uDE00!"}', .reject,
		err_limit_exceeded)

	wrong_shapes := ['[]', '{}', '{"flag":0}', '{"flag":true,"text":[]}', '{"flag":true,"extra":[{}]}']!
	for raw in wrong_shapes {
		assert_json_schema_result(&s, raw, .reject, err_type_mismatch)
	}
	assert_json_schema_result(&s, '{"flag":true,"extra":[{}]}', .ignore, 0)
	assert_json_schema_result(&s, '{"flag":true}', .unset, err_invalid_policy)
}

fn test_canonical_encoder_and_error_atomicity() {
	lim := default_test_limits()
	raw := '{"z":1,"\\u0061":{"d":4,"b":2}}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := parse(raw, lim, .reject) or {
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
	mut out := []u8{len: 128}
	defer {
		unsafe { out.free() }
	}
	n := encode_canonical_from_view_into(mut out, root, lim, .minimal) or {
		errors.destroy_error(err)
		assert false
		return
	}
	got := unsafe { tos(out.data, n) }
	assert got == '{"a":{"b":2,"d":4},"z":1}'

	// OwnedEncoder + NaN rejection + error atomicity
	mut oenc := new_encoder(32, lim, .escape_non_ascii) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		oenc.destroy()
	}
	oenc.begin_object() or {
		errors.destroy_error(err)
		assert false
		return
	}
	oenc.write_key('k') or {
		errors.destroy_error(err)
		assert false
		return
	}
	len_before := oenc.written_len()
	if _ := oenc.write_f64(math.nan()) {
		assert false
	} else {
		assert err.code() == err_non_finite_float
		errors.destroy_error(err)
	}
	assert oenc.written_len() == len_before
	oenc.write_string('😀') or {
		errors.destroy_error(err)
		assert false
		return
	}
	oenc.end_object() or {
		errors.destroy_error(err)
		assert false
		return
	}
	oenc.finish() or {
		errors.destroy_error(err)
		assert false
		return
	}
	bv := oenc.bytes_view()
	assert unsafe { tos(bv.data, bv.len) } == '{"k":"\\ud83d\\ude00"}'
}

fn concurrent_json_reader_worker(doc &JsonDocument) int {
	lim := default_test_limits()
	mut str_buf := []u8{len: 64}
	mut enc_buf := []u8{len: 256}
	defer {
		unsafe {
			str_buf.free()
			enc_buf.free()
		}
	}
	for i := 0; i < 200; i++ {
		root := doc.root() or {
			errors.destroy_error(err)
			return 1
		}
		a := root.get('a') or { return 2 }
		v1 := a.as_i64() or {
			errors.destroy_error(err)
			return 3
		}
		if v1 != 10 {
			return 4
		}
		// Escaped key lookup + unescape_string_into + raw_bytes + as_f64 + canonical encode
		ek := root.get('ek') or { return 5 }
		sn := ek.unescape_string_into(mut str_buf) or {
			errors.destroy_error(err)
			return 6
		}
		if sn != 4 || str_buf[0] != `h` || str_buf[3] != `i` {
			return 7
		}
		rb := ek.raw_bytes() or {
			errors.destroy_error(err)
			return 8
		}
		if rb.len == 0 {
			return 9
		}
		fv := root.get('flt') or { return 10 }
		fval := fv.as_f64() or {
			errors.destroy_error(err)
			return 11
		}
		if math.f64_bits(fval) != u64(0x3ff0000000000001) {
			return 12
		}
		arr := root.get('arr') or { return 13 }
		el := arr.at(1) or { return 14 }
		v2 := el.as_i64() or {
			errors.destroy_error(err)
			return 15
		}
		if v2 != 22 {
			return 16
		}
		cn := encode_canonical_from_view_into(mut enc_buf, root, lim, .minimal) or {
			errors.destroy_error(err)
			return 17
		}
		if cn < 20 {
			return 18
		}
	}
	return 0
}

fn test_concurrent_readonly_json_views_tsan() {
	lim := default_test_limits()
	raw := '{"a":10,"\\u0065k":"h\\n\\ti","flt":1.000000000000000112,"nested":{"x":1,"y":2},"arr":[11,22,33]}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc_ptr := unsafe { &JsonDocument(vcalloc(int(sizeof(JsonDocument)))) }
	assert doc_ptr != unsafe { nil }
	unsafe {
		*doc_ptr = parse(raw, lim, .reject) or {
			free(doc_ptr)
			errors.destroy_error(err)
			assert false
			return
		}
	}
	defer {
		doc_ptr.destroy()
		unsafe { free(doc_ptr) }
	}
	mut threads := []thread int{cap: 4}
	defer {
		unsafe { threads.free() }
	}
	for _ in 0 .. 4 {
		threads << spawn concurrent_json_reader_worker(doc_ptr)
	}
	results := threads.wait()
	defer {
		unsafe { results.free() }
	}
	for r in results {
		assert r == 0
	}
}

fn test_canonical_sort_escaped_key_order() {
	lim := default_test_limits()
	raw := '{"\\u007a":1,"a":2}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := parse(raw, lim, .reject) or {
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
	mut out := []u8{len: 64}
	defer {
		unsafe { out.free() }
	}
	n := encode_canonical_from_view_into(mut out, root, lim, .minimal) or {
		errors.destroy_error(err)
		assert false
		return
	}
	expected := '{"a":2,"z":1}'
	assert unsafe { tos(&out[0], n) } == expected
}

fn test_as_u64_rejects_u64_max_plus_one() {
	lim := default_test_limits()
	raw := '18446744073709551616'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := parse(raw, lim, .reject) or {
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
	if _ := root.as_u64() {
		assert false
	} else {
		assert err.code() == err_invalid_number
		errors.destroy_error(err)
	}
}

fn test_finite_float_bit_exact_roundtrip() {
	lim := default_test_limits()
	vals := [0.0, -0.0, 1.2345678901234567, -1e100, 1e-300, 5e-324]
	defer {
		unsafe { vals.free() }
	}
	mut buf := []u8{len: 512}
	defer {
		unsafe { buf.free() }
	}
	for v in vals {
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
		mut doc := parse(buf[0..n], lim, .reject) or {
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
		assert math.f64_bits(got) == math.f64_bits(v)
	}
}

fn build_mixed_depth_json(depth int) []u8 {
	// Total bytes: each odd level adds `{"a":` (5) + `}` (1) = 6;
	// each even level adds `[` (1) + `]` (1) = 2; innermost `1` (1).
	mut open_bytes := []u8{cap: depth * 5 + 1}
	mut close_bytes := []u8{cap: depth}
	defer {
		unsafe {
			open_bytes.free()
			close_bytes.free()
		}
	}
	for i := 0; i < depth; i++ {
		if i % 2 == 0 {
			open_bytes << `{`
			open_bytes << `"`
			open_bytes << `a`
			open_bytes << `"`
			open_bytes << `:`
			close_bytes << `}`
		} else {
			open_bytes << `[`
			close_bytes << `]`
		}
	}
	mut out := []u8{cap: open_bytes.len + 1 + close_bytes.len}
	for b in open_bytes {
		out << b
	}
	out << `1`
	for i := close_bytes.len - 1; i >= 0; i-- {
		out << close_bytes[i]
	}
	return out
}

fn test_depth_256_accepted_257_rejected_and_limits_validate() {
	assert max_supported_depth == 256
	over_lim := JsonLimits{
		max_bytes:        65536
		max_depth:        max_supported_depth + 1
		max_tokens:       4096
		max_string_bytes: 256
		max_members:      256
	}
	if _ := over_lim.validate() {
		assert false
	} else {
		assert err.code() == err_invalid_limits
		errors.destroy_error(err)
	}

	lim := JsonLimits{
		max_bytes:        65536
		max_depth:        max_supported_depth
		max_tokens:       4096
		max_string_bytes: 256
		max_members:      256
	}
	lim.validate() or {
		errors.destroy_error(err)
		assert false
		return
	}

	ok_raw := build_mixed_depth_json(256)
	defer {
		unsafe { ok_raw.free() }
	}
	mut doc := parse(ok_raw, lim, .reject) or {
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
	mut enc_buf := []u8{len: ok_raw.len}
	defer {
		unsafe { enc_buf.free() }
	}
	n := encode_canonical_from_view_into(mut enc_buf, root, lim, .minimal) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert n == ok_raw.len

	bad_raw := build_mixed_depth_json(257)
	defer {
		unsafe { bad_raw.free() }
	}
	if _ := parse(bad_raw, lim, .reject) {
		assert false
	} else {
		assert err.code() == err_depth_exceeded
		errors.destroy_error(err)
	}
}

fn test_encode_from_view_error_atomicity_sentinel() {
	lim := default_test_limits()
	raw := '{"z":{"b":[1,2,3],"a":"hi"},"a":true}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := parse(raw, lim, .reject) or {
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
	exact_len := raw.len
	sentinel := u8(0xaa)

	mut dst_preserve := []u8{len: exact_len - 1, init: sentinel}
	defer {
		unsafe { dst_preserve.free() }
	}
	if _ := encode_from_view_into(mut dst_preserve, root, .preserve, lim, .minimal) {
		assert false
	} else {
		assert err.code() == err_buffer_too_small
		errors.destroy_error(err)
	}
	for b in dst_preserve {
		assert b == sentinel
	}

	mut dst_canon := []u8{len: exact_len - 1, init: sentinel}
	defer {
		unsafe { dst_canon.free() }
	}
	if _ := encode_canonical_from_view_into(mut dst_canon, root, lim, .minimal) {
		assert false
	} else {
		assert err.code() == err_buffer_too_small
		errors.destroy_error(err)
	}
	for b in dst_canon {
		assert b == sentinel
	}
}

fn append_4digit_key_member(mut buf []u8, idx int, val int, with_comma bool) {
	if with_comma {
		buf << `,`
	}
	buf << `"`
	buf << `k`
	buf << `0` + u8((idx / 1000) % 10)
	buf << `0` + u8((idx / 100) % 10)
	buf << `0` + u8((idx / 10) % 10)
	buf << `0` + u8(idx % 10)
	buf << `"`
	buf << `:`
	if val == 0 {
		buf << `0`
		return
	}
	mut tmp := [16]u8{}
	mut len := 0
	mut cur := val
	for cur > 0 {
		tmp[len] = `0` + u8(cur % 10)
		len++
		cur /= 10
	}
	for i := len - 1; i >= 0; i-- {
		buf << tmp[i]
	}
}

fn test_large_5000_key_object_linear_parse_and_canonical_sort() {
	n_keys := 5000
	mut raw := []u8{cap: n_keys * 16 + 2}
	defer {
		unsafe { raw.free() }
	}
	raw << `{`
	for i := n_keys - 1; i >= 0; i-- {
		append_4digit_key_member(mut raw, i, i, i != n_keys - 1)
	}
	raw << `}`

	lim := JsonLimits{
		max_bytes:        u64(raw.len + 64)
		max_depth:        8
		max_tokens:       n_keys * 2 + 16
		max_string_bytes: 64
		max_members:      n_keys + 16
	}
	mut doc := parse(raw, lim, .reject) or {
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
	assert root.len() == n_keys
	v0 := root.get('k0000') or {
		assert false
		return
	}
	assert v0.as_i64() or {
		errors.destroy_error(err)
		assert false
		return
	} == 0
	v4999 := root.get('k4999') or {
		assert false
		return
	}
	assert v4999.as_i64() or {
		errors.destroy_error(err)
		assert false
		return
	} == 4999

	mut out := []u8{len: raw.len}
	defer {
		unsafe { out.free() }
	}
	written := encode_canonical_from_view_into(mut out, root, lim, .minimal) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert written == raw.len
	// Canonical output starts with {"k0000":0, and ends with ,"k4999":4999}
	assert unsafe { tos(&out[0], 10) } == '{"k0000":0'
	assert unsafe { tos(&out[written - 14], 14) } == ',"k4999":4999}'
}

fn assert_json_f64_bits(num_str string, expected_bits u64) {
	lim := default_test_limits()
	raw := num_str.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := parse(raw, lim, .reject) or {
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
	got := root.as_f64() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert math.f64_bits(got) == expected_bits
}

fn assert_json_f64_overflow(num_str string) {
	lim := default_test_limits()
	raw := num_str.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := parse(raw, lim, .reject) or {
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
	if _ := root.as_f64() {
		assert false
	} else {
		assert err.code() == err_non_finite_float
		errors.destroy_error(err)
	}
}

fn test_eisel_lemire_and_exact_decimal_f64_bit_exact() {
	// Signed zeros & huge exponents on zero
	assert_json_f64_bits('0', u64(0x0000000000000000))
	assert_json_f64_bits('-0', u64(0x8000000000000000))
	assert_json_f64_bits('-0.0', u64(0x8000000000000000))
	assert_json_f64_bits('0e999999999999', u64(0x0000000000000000))
	assert_json_f64_bits('-0e-999999999999', u64(0x8000000000000000))

	// Exact V 0.5.3 strconv.atof64 18-digit truncation regression: opposite sides of 1 + 2^-53
	assert_json_f64_bits('1.000000000000000111', u64(0x3ff0000000000000))
	assert_json_f64_bits('1.000000000000000112', u64(0x3ff0000000000001))

	// Exact halfway ties-to-even (exercises ExactDecimal fallback!)
	assert_json_f64_bits('1.00000000000000011102230246251565404236316680908203125', u64(0x3ff0000000000000))
	assert_json_f64_bits('1.0000000000000001110223024625156540423631668090820312500000001',
		u64(0x3ff0000000000001))
	assert_json_f64_bits('1.00000000000000033306690738754696212708950042724609375', u64(0x3ff0000000000002))

	// Subnormal & normal boundary transitions + 767-digit exact 2^-1075 midpoint!
	assert_json_f64_bits('4.9406564584124654e-324', u64(0x0000000000000001))
	assert_json_f64_bits('2.4703282292062327e-324', u64(0x0000000000000000))
	assert_json_f64_bits('2.4703282292062328e-324', u64(0x0000000000000001))
	assert_json_f64_bits('2.2250738585072011e-308', u64(0x000fffffffffffff))
	assert_json_f64_bits('2.2250738585072012e-308', u64(0x0010000000000000))
	assert_json_f64_bits('2.2250738585072014e-308', u64(0x0010000000000000))
	assert_json_f64_bits('1e-999999999999', u64(0x0000000000000000))
	assert_json_f64_bits('-1e-999999999999', u64(0x8000000000000000))
	half_min_sub := '2.4703282292062327208828439643411068618252990130716238221279284125033775363510437593264991818081799618989828234772285886546332835517796989819938739800539093906315035659515570226392290858392449105184435931802849936536152500319370457678249219365623669863658480757001585769269903706311928279558551332927834338409351978015531246597263579574622766465272827220056374006485499977096599470454020828166226237857393450736339007967761930577506740176324673600968951340535537458516661134223766678604162159680461914467291840300530057530849048765391711386591646239524912623653881879636239373280423891018672348497668235089863388587925628302755995657524455507255189313690836254779186948667994968324049705821028513185451396213837722826145437693412532098591327667236328125e-324'
	assert_json_f64_bits(half_min_sub, u64(0x0000000000000000))
	above_half_min_sub := '2.47032822920623272088284396434110686182529901307162382212792841250337753635104375932649918180817996189898282347722858865463328355177969898199387398005390939063150356595155702263922908583924491051844359318028499365361525003193704576782492193656236698636584807570015857692699037063119282795585513329278343384093519780155312465972635795746227664652728272200563740064854999770965994704540208281662262378573934507363390079677619305775067401763246736009689513405355374585166611342237666786041621596804619144672918403005300575308490487653917113865916462395249126236538818796362393732804238910186723484976682350898633885879256283027559956575244555072551893136908362547791869486679949683240497058210285131854513962138377228261454376934125320985913276672363281251e-324'
	assert_json_f64_bits(above_half_min_sub, u64(0x0000000000000001))

	// Max finite & exact overflow threshold (309-digit halfway for max_f64)
	assert_json_f64_bits('1.7976931348623157e308', u64(0x7fefffffffffffff))
	assert_json_f64_bits('-1.7976931348623157e308', u64(0xffefffffffffffff))
	assert_json_f64_bits('179769313486231580793728971405303415079934132710037826936173778980444968292764750946649017977587207096330286416692887910946555547851940402630657488671505820681908902000708383676273854845817711531764475730270069855571366959622842914819860834936475292719074168444365510704342711559699508093042880177904174497791',
		u64(0x7fefffffffffffff))
	assert_json_f64_overflow('179769313486231580793728971405303415079934132710037826936173778980444968292764750946649017977587207096330286416692887910946555547851940402630657488671505820681908902000708383676273854845817711531764475730270069855571366959622842914819860834936475292719074168444365510704342711559699508093042880177904174497792')
	assert_json_f64_overflow('1.7976931348623159e308')
	assert_json_f64_overflow('-1e309')
	assert_json_f64_overflow('1e99999999999999')

	// Clinger / Lemire / Gay hard cases + long >19-digit decimals + over-precise exact-double renderings
	assert_json_f64_bits('42.50', u64(0x4045400000000000))
	assert_json_f64_bits('7.205759403792793e16', u64(0x436fffffffffffff))
	assert_json_f64_bits('7.205759403792794e16', u64(0x4370000000000000))
	assert_json_f64_bits('9007199254740993', u64(0x4340000000000000))
	assert_json_f64_bits('9007199254740995', u64(0x4340000000000002))
	assert_json_f64_bits('3.141592653589793238462643383279', u64(0x400921fb54442d18))
	assert_json_f64_bits('0.1000000000000000055511151231257827', u64(0x3fb999999999999a))
}

fn test_f64_long_significand_exponent_cancellation() {
	// Regressions for Adv M1: exponent saturation must scale with token length so
	// compensating exponents on >1,000,000-digit numbers do not mis-round or spuriously overflow.
	n_zeros := 1000005
	lim := JsonLimits{
		max_bytes:        u64(n_zeros + 64)
		max_depth:        8
		max_tokens:       16
		max_string_bytes: 64
		max_members:      16
	}
	// Case 1: 1 + 1,000,005 zeros + e-1000005 == 1.0 (0x3ff0000000000000)
	mut buf1 := []u8{len: n_zeros + 10}
	defer {
		unsafe { buf1.free() }
	}
	buf1[0] = `1`
	for i := 1; i <= n_zeros; i++ {
		buf1[i] = `0`
	}
	exp1 := 'e-1000005'
	for i := 0; i < exp1.len; i++ {
		buf1[n_zeros + 1 + i] = exp1[i]
	}
	mut d1 := parse(buf1, lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		d1.destroy()
	}
	r1 := d1.root() or {
		errors.destroy_error(err)
		assert false
		return
	}
	v1 := r1.as_f64() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert math.f64_bits(v1) == u64(0x3ff0000000000000)

	// Case 2: 1 + 1,000,005 zeros + e-10000000 == 0.0 (NOT 1.0!)
	mut buf2 := []u8{len: n_zeros + 11}
	defer {
		unsafe { buf2.free() }
	}
	buf2[0] = `1`
	for i := 1; i <= n_zeros; i++ {
		buf2[i] = `0`
	}
	exp2 := 'e-10000000'
	for i := 0; i < exp2.len; i++ {
		buf2[n_zeros + 1 + i] = exp2[i]
	}
	mut d2 := parse(buf2, lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		d2.destroy()
	}
	r2 := d2.root() or {
		errors.destroy_error(err)
		assert false
		return
	}
	v2 := r2.as_f64() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert math.f64_bits(v2) == u64(0x0000000000000000)

	// Case 3: 0. + 1,000,005 zeros + 1 + e1000006 == 1.0 (positive exponent cancellation)
	mut buf3 := []u8{len: n_zeros + 11}
	defer {
		unsafe { buf3.free() }
	}
	buf3[0] = `0`
	buf3[1] = `.`
	for i := 0; i < n_zeros; i++ {
		buf3[2 + i] = `0`
	}
	buf3[2 + n_zeros] = `1`
	exp3 := 'e1000006'
	for i := 0; i < exp3.len; i++ {
		buf3[3 + n_zeros + i] = exp3[i]
	}
	mut d3 := parse(buf3, lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		d3.destroy()
	}
	r3 := d3.root() or {
		errors.destroy_error(err)
		assert false
		return
	}
	v3 := r3.as_f64() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert math.f64_bits(v3) == u64(0x3ff0000000000000)
}

fn test_swar_string_alignment_and_object_ht_promotion() {
	lim := default_test_limits()
	// Verify SWAR string scan catches control bytes & escapes at every byte alignment 0..15 in >32B strings
	mut sbuf := []u8{len: 40}
	defer {
		unsafe { sbuf.free() }
	}
	for off := 0; off < 16; off++ {
		sbuf[0] = `"`
		for i := 1; i < 39; i++ {
			sbuf[i] = `a`
		}
		sbuf[39] = `"`
		sbuf[1 + off + 8] = 0x1f // unescaped control char inside SWAR 8-byte window
		if _ := parse(sbuf, lim, .reject) {
			assert false
		} else {
			assert err.code() == err_syntax
			errors.destroy_error(err)
		}
		// Valid escape at same alignment
		sbuf[1 + off + 8] = `\\`
		sbuf[2 + off + 8] = `n`
		mut doc := parse(sbuf, lim, .reject) or {
			errors.destroy_error(err)
			assert false
			return
		}
		doc.destroy()
	}

	// Verify inline (<=8) to hash-table (9+) object duplicate promotion with escaped duplicate key
	raw_promo := '{"k1":1,"k2":2,"k3":3,"k4":4,"k5":5,"k6":6,"k7":7,"k8":8,"k9":9,"\\u006b1":99}'.bytes()
	defer {
		unsafe { raw_promo.free() }
	}
	if _ := parse(raw_promo, lim, .reject) {
		assert false
	} else {
		assert err.code() == err_duplicate_key
		errors.destroy_error(err)
	}
	mut doc_lw := parse(raw_promo, lim, .last_wins) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		doc_lw.destroy()
	}
	root := doc_lw.root() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert root.len() == 9
	k1 := root.get('k1') or {
		assert false
		return
	}
	assert k1.as_i64() or {
		errors.destroy_error(err)
		assert false
		return
	} == 99
}

fn root_view_extract_answer(v JsonView) !i64 {
	field := v.get('answer') or {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'missing answer')
	}
	return field.as_i64()
}

fn parse_and_extract_root_view(raw []u8, lim JsonLimits) !i64 {
	mut doc := parse(raw, lim, .reject)!
	defer {
		doc.destroy()
	}
	v := doc.root_view()!
	return root_view_extract_answer(v)
}

fn test_root_view_value_receiver_no_leak() {
	empty := JsonDocument{}
	if _ := empty.root_view() {
		assert false
	} else {
		assert err.code() == err_uninitialized
		errors.destroy_error(err)
	}

	lim := default_test_limits()
	raw := '{"answer":42,"nested":{"ok":true}}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	val := parse_and_extract_root_view(raw, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert val == 42

	mut doc := parse(raw, lim, .reject) or {
		errors.destroy_error(err)
		assert false
		return
	}
	v := doc.root_view() or {
		doc.destroy()
		errors.destroy_error(err)
		assert false
		return
	}
	assert v.kind() == .object_val
	assert v.len() == 2
	doc.destroy()
	if _ := doc.root_view() {
		assert false
	} else {
		assert err.code() == err_uninitialized
		errors.destroy_error(err)
	}
}
