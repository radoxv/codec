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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	mut doc := parse(raw, lim, .reject) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	bad_utf8 := [u8(`"`), 192, 175, `"`]
	defer {
		unsafe { bad_utf8.free() }
	}
	if _ := new_tokenizer(bad_utf8, lim) {
		assert false
	} else {
		assert err.code() == err_invalid_utf8
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	ctrl := [u8(`"`), 0x01, `"`]
	defer {
		unsafe { ctrl.free() }
	}
	if _ := parse(ctrl, lim, .reject) {
		assert false
	} else {
		assert err.code() == err_syntax
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	emoji := '"\\uD83D\\uDE00"'.bytes()
	defer {
		unsafe { emoji.free() }
	}
	mut doc := parse(emoji, lim, .reject) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	root := doc.root() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut out := []u8{len: 8}
	defer {
		unsafe { out.free() }
	}
	n := root.unescape_string_into(mut out) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert n == 4
	assert out[0] == 0xf0 && out[1] == 0x9f && out[2] == 0x98 && out[3] == 0x80
	s := root.as_string() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	// Error atomicity on Tokenizer.next()
	err_input := '[1, +2]'.bytes()
	defer {
		unsafe { err_input.free() }
	}
	mut t := new_tokenizer(err_input, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	_, _ = t.next() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	_, _ = t.next() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	pos_before := t.pos
	depth_before := t.depth
	if _, _ := t.next() {
		assert false
	} else {
		assert err.code() == err_invalid_number
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	mut doc := parse(raw, lim, .last_wins) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	root := doc.root() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert root.len() == 1
	a_view := root.get('a') or {
		assert false
		return
	}
	val := a_view.as_i64() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
		}
		unsafe { b.free() }
	}

	raw := '{"u64_only":9223372036854775808,"min_i":-9223372036854775808,"huge":1e309,"neg_zero":-0}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := parse(raw, lim, .reject) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	root := doc.root() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	u64_v := root.get('u64_only') or {
		assert false
		return
	}
	assert (u64_v.as_u64() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}) == u64(9223372036854775808)
	if _ := u64_v.as_i64() {
		assert false
	} else {
		assert err.code() == err_invalid_number
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	min_v := root.get('min_i') or {
		assert false
		return
	}
	assert (min_v.as_i64() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	nz_v := root.get('neg_zero') or {
		assert false
		return
	}
	assert (nz_v.as_i64() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
	mut doc := parse(raw, lim, .reject) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	validate_against_schema(&doc, &s, .reject) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
}

fn test_canonical_encoder_and_error_atomicity() {
	lim := default_test_limits()
	raw := '{"z":1,"\\u0061":{"d":4,"b":2}}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := parse(raw, lim, .reject) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	root := doc.root() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut out := []u8{len: 128}
	defer {
		unsafe { out.free() }
	}
	n := encode_canonical_from_view_into(mut out, root, lim, .minimal) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	got := unsafe { tos(out.data, n) }
	assert got == '{"a":{"b":2,"d":4},"z":1}'

	// OwnedEncoder + NaN rejection + error atomicity
	mut oenc := new_encoder(32, lim, .escape_non_ascii) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		oenc.destroy()
	}
	oenc.begin_object() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	oenc.write_key('k') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	len_before := oenc.written_len()
	if _ := oenc.write_f64(math.nan()) {
		assert false
	} else {
		assert err.code() == err_non_finite_float
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	assert oenc.written_len() == len_before
	oenc.write_string('😀') or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	oenc.end_object() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	oenc.finish() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	bv := oenc.bytes_view()
	assert unsafe { tos(bv.data, bv.len) } == '{"k":"\\ud83d\\ude00"}'
}

fn concurrent_json_reader_worker(doc &JsonDocument) int {
	for i := 0; i < 500; i++ {
		root := doc.root() or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			return 1
		}
		a := root.get('a') or { return 2 }
		v1 := a.as_i64() or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			return 3
		}
		if v1 != 10 {
			return 4
		}
		arr := root.get('arr') or { return 5 }
		el := arr.at(1) or { return 6 }
		v2 := el.as_i64() or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			return 7
		}
		if v2 != 22 {
			return 8
		}
	}
	return 0
}

fn test_concurrent_readonly_json_views_tsan() {
	lim := default_test_limits()
	raw := '{"a":10,"nested":{"x":1,"y":2},"arr":[11,22,33]}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc_ptr := unsafe { &JsonDocument(vcalloc(int(sizeof(JsonDocument)))) }
	assert doc_ptr != unsafe { nil }
	unsafe {
		*doc_ptr = parse(raw, lim, .reject) or {
			free(doc_ptr)
			errors.destroy_error_payload(err)
			err.free()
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	root := doc.root() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut out := []u8{len: 64}
	defer {
		unsafe { out.free() }
	}
	n := encode_canonical_from_view_into(mut out, root, lim, .minimal) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	root := doc.root() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	if _ := root.as_u64() {
		assert false
	} else {
		assert err.code() == err_invalid_number
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		enc.write_f64(v) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		enc.finish() or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		n := enc.written_len()
		mut doc := parse(buf[0..n], lim, .reject) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		root := doc.root() or {
			doc.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		got := root.as_f64() or {
			doc.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}

	lim := JsonLimits{
		max_bytes:        65536
		max_depth:        max_supported_depth
		max_tokens:       4096
		max_string_bytes: 256
		max_members:      256
	}
	lim.validate() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}

	ok_raw := build_mixed_depth_json(256)
	defer {
		unsafe { ok_raw.free() }
	}
	mut doc := parse(ok_raw, lim, .reject) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	root := doc.root() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	mut enc_buf := []u8{len: ok_raw.len}
	defer {
		unsafe { enc_buf.free() }
	}
	n := encode_canonical_from_view_into(mut enc_buf, root, lim, .minimal) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}

fn test_encode_from_view_error_atomicity_sentinel() {
	lim := default_test_limits()
	raw := '{"z":{"b":[1,2,3],"a":"hi"},"a":true}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := parse(raw, lim, .reject) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	root := doc.root() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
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
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		doc.destroy()
	}
	root := doc.root() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert root.len() == n_keys
	v0 := root.get('k0000') or {
		assert false
		return
	}
	assert v0.as_i64() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	} == 0
	v4999 := root.get('k4999') or {
		assert false
		return
	}
	assert v4999.as_i64() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	} == 4999

	mut out := []u8{len: raw.len}
	defer {
		unsafe { out.free() }
	}
	written := encode_canonical_from_view_into(mut out, root, lim, .minimal) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert written == raw.len
	// Canonical output starts with {"k0000":0, and ends with ,"k4999":4999}
	assert unsafe { tos(&out[0], 10) } == '{"k0000":0'
	assert unsafe { tos(&out[written - 14], 14) } == ',"k4999":4999}'
}
