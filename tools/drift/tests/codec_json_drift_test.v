module main

import base.errors
import codec.json as cjson
import codec.schema
import drift_v
import math
import x.json2

struct DriftSensorReading {
	sensor_id i64
	reading   f64
}

fn default_json_limits() cjson.JsonLimits {
	return cjson.JsonLimits{
		max_bytes:        65536
		max_depth:        32
		max_tokens:       4096
		max_string_bytes: 4096
		max_members:      256
	}
}

fn default_json_schema_limits() schema.SchemaLimits {
	return schema.SchemaLimits{
		max_fields:     32
		max_name_bytes: 64
	}
}

fn json_token_kind_name(k cjson.TokenKind) string {
	return match k {
		.unset { 'unset' }
		.object_start { 'object_start' }
		.object_end { 'object_end' }
		.array_start { 'array_start' }
		.array_end { 'array_end' }
		.key_name { 'key_name' }
		.string_lit { 'string_lit' }
		.number_lit { 'number_lit' }
		.bool_true { 'bool_true' }
		.bool_false { 'bool_false' }
		.null_lit { 'null_lit' }
	}
}

fn decode_json_u8_samples(any_val json2.Any) ![]u8 {
	arr := any_val as []json2.Any
	mut out := []u8{cap: arr.len}
	for item in arr {
		match item {
			i64 { out << u8(item) }
			int { out << u8(item) }
			f64 { out << u8(item) }
			else { return error('sample item is not an integer') }
		}
	}
	return out
}

fn bytes_to_hex_json(data []u8) string {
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

fn must_json_schema_ptr(name string, fields []schema.FieldSpec) &schema.Schema {
	mut p := unsafe { &schema.Schema(vcalloc(int(sizeof(schema.Schema)))) }
	unsafe {
		*p = schema.new_schema(name, schema.SchemaVersion{ major: 1 }, fields, default_json_schema_limits()) or {
			errors.destroy_error(err)
			panic('unexpected new_schema failure')
		}
	}
	return p
}

fn free_json_schema_ptr(mut p &schema.Schema) {
	p.destroy()
	unsafe { free(p) }
}

fn parse_doc_ptr(input []u8, lim cjson.JsonLimits, dup cjson.DuplicateKeyPolicy) !&cjson.JsonDocument {
	doc := cjson.parse(input, lim, dup)!
	mut p := unsafe { &cjson.JsonDocument(vcalloc(int(sizeof(cjson.JsonDocument)))) }
	unsafe {
		*p = doc
	}
	return p
}

fn free_doc_ptr(mut p &cjson.JsonDocument) {
	p.destroy()
	unsafe { free(p) }
}

fn extract_root_view_k(view cjson.JsonView) !i64 {
	field := view.get('k') or { return error('missing key k in root view') }
	return field.as_i64()
}

fn inspect_root_view(raw []u8, lim cjson.JsonLimits) !(i64, bool) {
	mut doc := cjson.parse(raw, lim, .reject)!
	defer {
		doc.destroy()
	}
	view := doc.root_view()!
	return extract_root_view_k(view)!, view.is_valid()
}

fn destroyed_root_view_code(lim cjson.JsonLimits) !int {
	raw := '{}'.bytes()
	defer {
		unsafe { raw.free() }
	}
	mut doc := cjson.parse(raw, lim, .reject)!
	doc.destroy()
	if _ := doc.root_view() {
		return 0
	} else {
		code := errors.code_of(err)
		errors.destroy_error(err)
		return code
	}
}

fn run_codec_json_case(mut ctx drift_v.DriftContext, case_id string) ! {
	op := ctx.when_str(case_id, 'operation')!
	lim := default_json_limits()
	mut ok := true
	mut err_code := ''
	mut category := ''
	mut int_out := i64(0)
	mut bool_out := false
	mut text_out := ''
	mut observed_writes := []string{cap: 2}
	mut out_before := 'empty'
	mut out_after := 'empty'
	mut cursor_before := 'empty'
	mut cursor_after := 'empty'
	defer {
		unsafe {
			if ctx.in_mutation && observed_writes.cap > 0 {
				observed_writes.free()
			}
			if out_before != 'empty' {
				out_before.free()
			}
			if out_after != 'empty' {
				out_after.free()
			}
			if cursor_before != 'empty' {
				cursor_before.free()
			}
			if cursor_after != 'empty' {
				cursor_after.free()
			}
		}
	}

	match op {
		'tokenize_valid' {
			txt := ctx.when_str(case_id, 'text_arg')!
			raw := txt.bytes()
			defer {
				unsafe { raw.free() }
			}
			mut tok := cjson.new_tokenizer(raw, lim)!
			mut tok_end := 0
			mut count := 0
			cursor_before = 'pos=${tok_end},count=${count}'
			mut kinds := []string{cap: 16}
			defer {
				unsafe { kinds.free() }
			}
			for {
				t, has_tok := tok.next()!
				if !has_tok {
					break
				}
				tok_end = t.end
				kinds << json_token_kind_name(t.kind)
				count++
			}
			_, after_eof := tok.next()!
			int_out = i64(count)
			bool_out = !after_eof
			text_out = kinds.join(',')
			cursor_after = 'pos=${tok_end},count=${count}'
		}
		'parse_bom' {
			raw := [u8(0xef), 0xbb, 0xbf, `{`, `}`]
			defer {
				unsafe { raw.free() }
			}
			if mut doc := cjson.parse(raw, lim, .reject) {
				doc.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'parse_invalid_utf8' {
			samples_any := ctx.when_any(case_id, 'samples')!
			samples := decode_json_u8_samples(samples_any)!
			defer {
				unsafe { samples.free() }
			}
			if mut doc := cjson.parse(samples, lim, .reject) {
				doc.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'parse_surrogate' {
			txt := ctx.when_str(case_id, 'text_arg')!
			raw := txt.bytes()
			defer {
				unsafe { raw.free() }
			}
			if mut doc := cjson.parse(raw, lim, .reject) {
				doc.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'unescape_string' {
			txt := ctx.when_str(case_id, 'text_arg')!
			raw := txt.bytes()
			defer {
				unsafe { raw.free() }
			}
			mut doc := parse_doc_ptr(raw, lim, .reject)!
			defer {
				free_doc_ptr(mut doc)
			}
			root := doc.root()!
			mut out := []u8{len: 16, init: u8(0)}
			defer {
				unsafe { out.free() }
			}
			out_before = bytes_to_hex_json(out)
			n := root.unescape_string_into(mut out)!
			int_out = i64(n)
			text_out = bytes_to_hex_json(out[0..n])
			out_after = bytes_to_hex_json(out)
		}
		'parse_depth_boundary' {
			limit := int(ctx.when_int(case_id, 'int_limit')!)
			depth_lim := cjson.JsonLimits{
				max_bytes:        lim.max_bytes
				max_depth:        limit
				max_tokens:       lim.max_tokens
				max_string_bytes: lim.max_string_bytes
				max_members:      lim.max_members
			}
			mut ok_buf := []u8{cap: limit * 2 + 1}
			defer {
				unsafe { ok_buf.free() }
			}
			for _ in 0 .. limit {
				ok_buf << `[`
			}
			ok_buf << `1`
			for _ in 0 .. limit {
				ok_buf << `]`
			}
			if mut doc_ok := cjson.parse(ok_buf, depth_lim, .reject) {
				bool_out = true
				doc_ok.destroy()
			} else {
				errors.destroy_error(err)
			}

			mut bad_buf := []u8{cap: (limit + 1) * 2 + 1}
			defer {
				unsafe { bad_buf.free() }
			}
			for _ in 0 .. (limit + 1) {
				bad_buf << `[`
			}
			bad_buf << `1`
			for _ in 0 .. (limit + 1) {
				bad_buf << `]`
			}
			if mut doc_bad := cjson.parse(bad_buf, depth_lim, .reject) {
				doc_bad.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'duplicate_escaped_keys' {
			txt := ctx.when_str(case_id, 'text_arg')!
			raw := txt.bytes()
			defer {
				unsafe { raw.free() }
			}
			mut rej_code := ''
			if mut doc_rej := cjson.parse(raw, lim, .reject) {
				doc_rej.destroy()
			} else {
				rej_code = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			mut doc_lw := parse_doc_ptr(raw, lim, .last_wins)!
			defer {
				free_doc_ptr(mut doc_lw)
			}
			root := doc_lw.root()!
			val_view := root.get('a') or { return error('missing key a after last_wins') }
			int_out = val_view.as_i64()!
			text_out = rej_code
		}
		'numeric_boundaries' {
			u64_raw := '18446744073709551615'.bytes()
			defer {
				unsafe { u64_raw.free() }
			}
			mut doc_u64 := parse_doc_ptr(u64_raw, lim, .reject)!
			defer {
				free_doc_ptr(mut doc_u64)
			}
			v_u64 := doc_u64.root()!
			u_val := v_u64.as_u64()!
			mut c1 := ''
			if _ := v_u64.as_i64() {
			} else {
				c1 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}

			inf_raw := '1e309'.bytes()
			defer {
				unsafe { inf_raw.free() }
			}
			mut doc_inf := parse_doc_ptr(inf_raw, lim, .reject)!
			defer {
				free_doc_ptr(mut doc_inf)
			}
			v_inf := doc_inf.root()!
			mut c2 := ''
			if _ := v_inf.as_f64() {
			} else {
				c2 = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}

			bool_out = (u_val == u64(18446744073709551615))
			text_out = '${c1}|${c2}'
			unsafe {
				c1.free()
				c2.free()
			}
		}
		'decode_and_validate_schema' {
			txt := ctx.when_str(case_id, 'text_arg')!
			raw := txt.bytes()
			defer {
				unsafe { raw.free() }
			}
			rec := cjson.decode[DriftSensorReading](raw, lim, .reject, .reject)!
			int_out = rec.sensor_id

			mut doc := parse_doc_ptr(raw, lim, .reject)!
			defer {
				free_doc_ptr(mut doc)
			}
			fields := [
				schema.FieldSpec{
					id:          1
					name:        'sensor_id'
					kind:        .i64_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'reading'
					kind:        .f64_t
					requirement: .required
				},
			]
			defer {
				unsafe { fields.free() }
			}
			mut s := must_json_schema_ptr('SensorReading', fields)
			defer {
				free_json_schema_ptr(mut s)
			}
			cjson.validate_against_schema(doc, s, .reject)!
			bool_out = (rec.reading == 19.5)
		}
		'canonical_encode_and_nan' {
			txt := ctx.when_str(case_id, 'text_arg')!
			raw := txt.bytes()
			defer {
				unsafe { raw.free() }
			}
			mut doc := parse_doc_ptr(raw, lim, .reject)!
			defer {
				free_doc_ptr(mut doc)
			}
			root := doc.root()!
			mut out := []u8{len: 256, init: u8(0)}
			defer {
				unsafe { out.free() }
			}
			out_before = bytes_to_hex_json(out)
			n := cjson.encode_canonical_from_view_into(mut out, root, lim, .minimal)!
			encoded_str := out[0..n].bytestr()
			defer {
				unsafe { encoded_str.free() }
			}
			out_after = bytes_to_hex_json(out)

			mut nan_buf := []u8{len: 64, init: u8(0)}
			defer {
				unsafe { nan_buf.free() }
			}
			mut enc := cjson.new_encoder_into(mut nan_buf, lim, .minimal)!
			mut nan_code := ''
			if _ := enc.write_f64(math.nan()) {
			} else {
				nan_code = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			text_out = '${encoded_str}|${nan_code}'
			unsafe {
				nan_code.free()
			}
		}
		'float_f64_bit_exact' {
			arr_raw := '[-0.0,1.000000000000000111,1.000000000000000112,2.2250738585072011e-308,4.9406564584124654e-324,1.7976931348623159e308,1.00000000000000011102230246251565404236316680908203125]'.bytes()
			defer {
				unsafe { arr_raw.free() }
			}
			mut doc := parse_doc_ptr(arr_raw, lim, .reject)!
			defer {
				free_doc_ptr(mut doc)
			}
			root := doc.root()!
			v0 := root.at(0) or { return error('missing 0') }
			v1 := root.at(1) or { return error('missing 1') }
			v2 := root.at(2) or { return error('missing 2') }
			v3 := root.at(3) or { return error('missing 3') }
			v4 := root.at(4) or { return error('missing 4') }
			v5 := root.at(5) or { return error('missing 5') }
			v6 := root.at(6) or { return error('missing 6') }
			b0 := math.f64_bits(v0.as_f64()!)
			b1 := math.f64_bits(v1.as_f64()!)
			b2 := math.f64_bits(v2.as_f64()!)
			b3 := math.f64_bits(v3.as_f64()!)
			b4 := math.f64_bits(v4.as_f64()!)
			b6 := math.f64_bits(v6.as_f64()!)
			mut ov_code := ''
			if _ := v5.as_f64() {
			} else {
				ov_code = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
			bool_out = b6 == u64(0x3ff0000000000000)
			text_out = '${b0:016x}|${b1:016x}|${b2:016x}|${b3:016x}|${b4:016x}|${ov_code}'
			unsafe {
				ov_code.free()
			}
		}
		'root_view_valid' {
			txt := ctx.when_str(case_id, 'text_arg')!
			raw := txt.bytes()
			defer {
				unsafe { raw.free() }
			}
			int_out, bool_out = inspect_root_view(raw, lim)!
		}
		'root_view_uninitialized' {
			empty := cjson.JsonDocument{}
			if _ := empty.root_view() {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			bool_out = destroyed_root_view_code(lim)! == 30203
		}
		else {
			return error('unsupported operation: ${op}')
		}
	}

	if out_before != out_after {
		observed_writes << 'out'
	}
	if cursor_before != cursor_after {
		observed_writes << 'cursor'
	}

	mut out_frame := map[string]json2.Any{}
	out_frame['before'] = json2.Any(out_before)
	out_frame['after'] = json2.Any(out_after)
	mut cursor_frame := map[string]json2.Any{}
	cursor_frame['before'] = json2.Any(cursor_before)
	cursor_frame['after'] = json2.Any(cursor_after)
	mut frame_map := map[string]json2.Any{}
	frame_map['out'] = json2.Any(out_frame)
	frame_map['cursor'] = json2.Any(cursor_frame)
	frame_json := json2.Any(frame_map).json_str()
	defer {
		unsafe { frame_json.free() }
	}
	ctx.check_frame(case_id, frame_json)!

	mut obs_map := map[string]json2.Any{}
	obs_map['ok'] = json2.Any(ok)
	obs_map['error_code'] = json2.Any(err_code)
	obs_map['category'] = json2.Any(category)
	obs_map['int_output'] = json2.Any(int_out)
	obs_map['bool_output'] = json2.Any(bool_out)
	obs_map['text_output'] = json2.Any(text_out)
	obs := json2.Any(obs_map).json_str()
	defer {
		unsafe {
			obs.free()
			if err_code != '' {
				err_code.free()
			}
			if text_out != '' {
				text_out.free()
			}
		}
	}
	ctx.check_projection(case_id, obs)!
	if !ctx.in_mutation {
		payload := json2.decode[json2.Any](obs)!
		ctx.record_observation_with_writes(case_id, payload, observed_writes)
	}
}

fn test_codec_json_contract() ! {
	cases := [
		'tokenizer-streams-exact-9-tokens-and-eof',
		'utf8-bom-rejected',
		'invalid-utf8-input-rejected',
		'lone-high-low-and-reversed-surrogates-rejected',
		'valid-surrogate-pair-unescaped-to-utf8',
		'depth-limit-accepts-exact-n-rejects-n-plus-1',
		'escaped-duplicate-key-reject-vs-last-wins',
		'numeric-u64-vs-i64-and-1e309-overflow-rejected',
		'typed-decode-and-schema-validation',
		'canonical-encoder-sorts-decoded-keys-and-rejects-nan',
		'float-f64-bit-exact-halfway-and-subnormal',
		'root-view-value-receiver-reads-valid-document',
		'root-view-rejects-uninitialized-and-destroyed-document',
	]
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'codec-json'
		test:     'tools.drift.tests.codec_json_drift_test#test_codec_json_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_codec_json_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
