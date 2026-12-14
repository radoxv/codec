module main

import base.errors
import codec
import codec.compress as ccomp
import codec.interop
import codec.json as cjson
import codec.schema
import codec.schema_codec
import codec.text

fn demo_add_one(args &interop.AbiArg, argc i32, out &interop.AbiArg, _ voidptr) i32 {
	if argc < 1 || unsafe { args == nil } || unsafe { out == nil } {
		return i32(interop.AbiStatus.invalid_input)
	}
	v := unsafe { args[0] }.as_i64() or {
		st := interop.status_from_error(err)
		errors.destroy_error(err)
		return i32(st)
	}
	unsafe {
		*out = interop.arg_i64(v + 1)
	}
	return i32(interop.AbiStatus.ok)
}

fn check_core_read(data []u8, framed_slice []u8, limits codec.Limits) ! {
	mut r := unsafe { &codec.Reader(vcalloc(int(sizeof(codec.Reader)))) }
	if r == unsafe { nil } {
		return error('unable to allocate reader')
	}
	defer {
		unsafe { free(r) }
	}
	unsafe {
		*r = codec.new_reader(data, .little, limits)!
	}
	v_u32 := r.read_u32()!
	v_svar := r.read_svarint()!
	fv, _ := codec.decode_frame(framed_slice, .crc32c, limits)!
	if v_u32 != u32(0x12345678) || v_svar != -42 || !fv.checksum_verified || fv.payload.len != 5 {
		return error('codec core roundtrip mismatch')
	}
	println('1. codec: ok')
}

fn run_core_demo(limits codec.Limits) ! {
	mut raw := []u8{len: 32}
	defer {
		unsafe { raw.free() }
	}
	mut w := codec.new_writer_into(mut raw, .little, limits)!
	w.write_u32(u32(0x12345678))!
	w.write_svarint(-42)!

	mut framed := []u8{len: 64}
	defer {
		unsafe { framed.free() }
	}
	fl := codec.encode_frame_into(mut framed, w.bytes_view(), .crc32c, limits)!
	check_core_read(w.bytes_view(), framed[..fl], limits)!
}

fn run_wire_demo(s &schema.Schema, limits codec.Limits) ! {
	mut pb := unsafe { &schema_codec.CompiledCodec(vcalloc(int(sizeof(schema_codec.CompiledCodec)))) }
	if pb == unsafe { nil } {
		return error('unable to allocate compiled codec')
	}
	defer {
		pb.destroy()
		unsafe { free(pb) }
	}
	unsafe {
		*pb = schema_codec.compile(s, .protobuf_wire, .canonical, .reject, limits)!
	}
	mut rec := unsafe { &schema_codec.Record(vcalloc(int(sizeof(schema_codec.Record)))) }
	if rec == unsafe { nil } {
		return error('unable to allocate record')
	}
	defer {
		rec.destroy()
		unsafe { free(rec) }
	}
	unsafe {
		*rec = schema_codec.new_record(s)!
	}
	rec.set_u64(1, 7)!
	rec.set_i64(2, -77)!
	wire := schema_codec.encode_record(pb, rec)!
	defer {
		unsafe { wire.free() }
	}
	mut decoded := unsafe { &schema_codec.Record(vcalloc(int(sizeof(schema_codec.Record)))) }
	if decoded == unsafe { nil } {
		return error('unable to allocate decoded record')
	}
	defer {
		decoded.destroy()
		unsafe { free(decoded) }
	}
	unsafe {
		*decoded = schema_codec.decode_record(pb, wire)!
	}
	got_reading := decoded.get_i64(2) or { return error('missing decoded reading') }
	if got_reading != -77 || wire.len == 0 {
		return error('schema_codec roundtrip mismatch')
	}
	println('4. codec.schema_codec: ok')
}

fn run_interop_demo(s &schema.Schema) ! {
	mut layout := interop.c_abi_layout(s)!
	defer {
		layout.destroy()
	}
	provider := interop.new_abi_version(1, 2, 0, layout.layout_hash())!
	consumer := interop.new_abi_version(1, 0, 0, layout.layout_hash())!
	mut cf := interop.new_call_frame(4)!
	defer {
		cf.destroy()
	}
	cf.push(interop.arg_i64(42))!
	out_arg := cf.call(demo_add_one, unsafe { nil })!
	out_val := out_arg.as_i64()!
	cf.reset()
	cf.push(interop.arg_i32(42))!
	mut wrong_tag_rejected := false
	cf.call(demo_add_one, unsafe { nil }) or {
		if errors.code_of(err) == interop.err_invalid_policy {
			wrong_tag_rejected = true
		}
		errors.destroy_error(err)
		interop.AbiArg{}
	}
	if !provider.compatible(consumer) || out_val != 43 || layout.size_bytes() != 16
		|| !wrong_tag_rejected {
		return error('interop demo mismatch')
	}
	println('7. codec.interop: ok')
}

fn run_schema_and_wire_demo(limits codec.Limits) ! {
	slimits := schema.SchemaLimits{
		max_fields:     16
		max_name_bytes: 64
	}
	v1_fields := [
		schema.FieldSpec{
			id:          1
			name:        'sensor_id'
			kind:        .u32_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'reading'
			kind:        .i64_t
			requirement: .required
		},
	]
	defer {
		unsafe { v1_fields.free() }
	}
	mut s_v1 := schema.new_schema('Telemetry', schema.SchemaVersion{ major: 1, minor: 0, patch: 0 },
		v1_fields, slimits)!
	defer {
		s_v1.destroy()
	}
	fp := s_v1.fingerprint_hex()!
	defer {
		unsafe { fp.free() }
	}

	v2_fields := [
		schema.FieldSpec{
			id:          1
			name:        'sensor_id'
			kind:        .u32_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          2
			name:        'reading'
			kind:        .i64_t
			requirement: .required
		},
		schema.FieldSpec{
			id:          3
			name:        'unit'
			kind:        .string_t
			requirement: .optional
			max_bytes:   32
		},
	]
	defer {
		unsafe { v2_fields.free() }
	}
	mut s_v2 := schema.new_schema('Telemetry', schema.SchemaVersion{ major: 1, minor: 1, patch: 0 },
		v2_fields, slimits)!
	defer {
		s_v2.destroy()
	}
	mut compat := s_v2.compatible(&s_v1, .backward, .exact_only)!
	defer {
		compat.destroy()
	}
	if !compat.is_compatible() || fp.len != 64 {
		return error('schema compatibility or fingerprint mismatch')
	}
	println('2. codec.schema: ok')

	run_wire_demo(&s_v1, limits)!
	run_interop_demo(&s_v1)!
}

fn run_json_demo() ! {
	jlimits := cjson.JsonLimits{
		max_bytes:        4096
		max_depth:        16
		max_tokens:       128
		max_string_bytes: 512
		max_members:      32
	}
	input_json := '{"b":1,"a":"ok"}'.bytes()
	defer {
		unsafe { input_json.free() }
	}
	mut doc := cjson.parse(input_json, jlimits, .reject)!
	defer {
		doc.destroy()
	}
	root := doc.root()!
	a_view := root.get('a') or { return error('missing key a') }
	a_val := a_view.as_string()!
	defer {
		unsafe { a_val.free() }
	}
	mut out_buf := []u8{len: 128}
	defer {
		unsafe { out_buf.free() }
	}
	n := cjson.encode_canonical_from_view_into(mut out_buf, root, jlimits, .minimal)!
	canon := unsafe { tos(out_buf.data, n) }
	if a_val != 'ok' || canon != '{"a":"ok","b":1}' {
		return error('json demo mismatch')
	}
	println('3. codec.json: ok')
}

fn run_text_demo() ! {
	tlimits := text.TextLimits{
		max_output_bytes:  1024
		max_combining_run: 32
	}
	tv := text.view('Cafe\u0301')!
	mut g_count := 0
	for _ in tv.graphemes() {
		g_count++
	}
	mut nfc := text.normalize(tv, .nfc, tlimits)!
	defer {
		nfc.destroy()
	}
	nfc_view := nfc.as_view()!
	u18_tv := text.view('\u209D')!
	mut u18_nfkc := text.normalize_with_profile(u18_tv, .nfkc, .u18_0, tlimits)!
	defer {
		u18_nfkc.destroy()
	}
	if g_count != 4 || tv.codepoint_count() != 5 || nfc_view.codepoint_count() != 4
		|| u18_nfkc.as_str() != 'w' {
		return error('text demo mismatch')
	}
	println('5. codec.text: ok')
}

fn run_compress_demo() ! {
	climits := ccomp.Limits{
		max_input_bytes:       4096
		max_output_bytes:      4096
		max_expansion_ratio:   16
		min_ratio_check_bytes: 64
		max_memory_bytes:      65536
		max_dictionary_bytes:  1024
	}
	s1 := '{"sensor":"alpha","unit":"celsius","status":"ok"}'.bytes()
	s2 := '{"sensor":"beta","unit":"celsius","status":"ok"}'.bytes()
	payload := '{"sensor":"gamma","unit":"celsius","status":"ok"}'.bytes()
	defer {
		unsafe {
			s1.free()
			s2.free()
			payload.free()
		}
	}
	samples := [s1, s2]
	defer {
		unsafe { samples.free() }
	}
	mut dict := ccomp.train_dictionary(samples, 512, climits)!
	defer {
		dict.destroy()
	}
	mut compressed := ccomp.encode_with_dictionary(payload, &dict, .fast, climits)!
	defer {
		compressed.destroy()
	}
	mut decompressed := ccomp.decode_with_dictionary(compressed.bytes(), &dict, climits)!
	defer {
		decompressed.destroy()
	}
	if dict.id() == 0 || compressed.len() == 0 || decompressed.bytes() != payload {
		return error('compress demo mismatch')
	}
	println('6. codec.compress: ok')
}

fn run_all() ! {
	limits := codec.Limits{
		max_frame_bytes:   4096
		max_nesting_depth: 16
		max_elements:      64
		max_string_bytes:  1024
	}
	run_core_demo(limits)!
	run_schema_and_wire_demo(limits)!
	run_json_demo()!
	run_text_demo()!
	run_compress_demo()!
}

fn main() {
	run_all() or { panic(err) }
}
