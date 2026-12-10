module main

import base.errors
import codec
import codec.schema
import codec.schema_codec
import drift_v
import kernels.bytes
import x.json2

struct DriftMigrationStruct {
	id    i64 @[schema.FieldId: 1]
	added i64 @[schema.FieldId: 3]
}

fn default_sc_codec_limits() codec.Limits {
	return codec.Limits{
		max_frame_bytes:   65536
		max_nesting_depth: 16
		max_elements:      64
		max_string_bytes:  4096
	}
}

fn default_sc_schema_limits() schema.SchemaLimits {
	return schema.SchemaLimits{
		max_fields:     32
		max_name_bytes: 64
	}
}

fn decode_sc_u8_samples(any_val json2.Any) ![]u8 {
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

fn decode_sc_f64(any_val json2.Any) !f64 {
	match any_val {
		f64 { return any_val }
		i64 { return f64(any_val) }
		int { return f64(any_val) }
		else { return error('float_input is not numeric') }
	}
}

fn bytes_to_hex_sc(data []u8) string {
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

fn must_sc_schema_ptr(name string, fields []schema.FieldSpec) &schema.Schema {
	mut p := unsafe { &schema.Schema(vcalloc(int(sizeof(schema.Schema)))) }
	unsafe {
		*p = schema.new_schema(name, schema.SchemaVersion{ major: 1 }, fields, default_sc_schema_limits()) or {
			errors.destroy_error(err)
			panic('unexpected new_schema failure')
		}
	}
	return p
}

fn free_sc_schema_ptr(mut p &schema.Schema) {
	p.destroy()
	unsafe { free(p) }
}

fn compile_sc_ptr(s &schema.Schema, format schema_codec.WireFormat, det schema_codec.DeterminismPolicy, unk schema_codec.UnknownFieldPolicy, lim codec.Limits) !&schema_codec.CompiledCodec {
	cc := schema_codec.compile(s, format, det, unk, lim)!
	mut p := unsafe { &schema_codec.CompiledCodec(vcalloc(int(sizeof(schema_codec.CompiledCodec)))) }
	unsafe {
		*p = cc
	}
	return p
}

fn free_sc_compiled_ptr(mut p &schema_codec.CompiledCodec) {
	p.destroy()
	unsafe { free(p) }
}

fn new_sc_record_ptr(s &schema.Schema) !&schema_codec.Record {
	rec := schema_codec.new_record(s)!
	mut p := unsafe { &schema_codec.Record(vcalloc(int(sizeof(schema_codec.Record)))) }
	unsafe {
		*p = rec
	}
	return p
}

fn decode_sc_record_ptr(c &schema_codec.CompiledCodec, src []u8) !&schema_codec.Record {
	rec := schema_codec.decode_record(c, src)!
	mut p := unsafe { &schema_codec.Record(vcalloc(int(sizeof(schema_codec.Record)))) }
	unsafe {
		*p = rec
	}
	return p
}

fn free_sc_record_ptr(mut p &schema_codec.Record) {
	p.destroy()
	unsafe { free(p) }
}

fn plan_sc_migration_ptr(src &schema.Schema, dst &schema.Schema, lossy schema_codec.LossyPolicy, evo schema.TypeEvolutionPolicy) !&schema_codec.Migration {
	mig := schema_codec.plan_migration(src, dst, lossy, evo)!
	mut p := unsafe { &schema_codec.Migration(vcalloc(int(sizeof(schema_codec.Migration)))) }
	unsafe {
		*p = mig
	}
	return p
}

fn free_sc_migration_ptr(mut p &schema_codec.Migration) {
	p.destroy()
	unsafe { free(p) }
}

fn apply_sc_migration_ptr(m &schema_codec.Migration, old &schema_codec.Record) !&schema_codec.Record {
	rec := m.apply(old)!
	mut p := unsafe { &schema_codec.Record(vcalloc(int(sizeof(schema_codec.Record)))) }
	unsafe {
		*p = rec
	}
	return p
}

fn run_codec_schema_codec_case(mut ctx drift_v.DriftContext, case_id string) ! {
	op := ctx.when_str(case_id, 'operation')!
	lim := default_sc_codec_limits()
	mut ok := true
	mut err_code := ''
	mut category := ''
	mut int_out := i64(0)
	mut int_sec := i64(0)
	mut bool_out := false
	mut bool_sec := false
	mut text_out := ''
	mut observed_writes := []string{cap: 2}
	mut out_before := 'empty'
	mut out_after := 'empty'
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
		}
	}

	match op {
		'protobuf_golden' {
			iv := ctx.when_int(case_id, 'int_input')!
			tv := ctx.when_str(case_id, 'text_arg')!
			fields := [
				schema.FieldSpec{
					id:          1
					name:        'val'
					kind:        .i64_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'label'
					kind:        .string_t
					requirement: .required
				},
			]
			defer {
				unsafe { fields.free() }
			}
			mut s := must_sc_schema_ptr('PbGolden', fields)
			defer {
				free_sc_schema_ptr(mut s)
			}
			mut cc := compile_sc_ptr(s, .protobuf_wire, .canonical, .reject, lim)!
			defer {
				free_sc_compiled_ptr(mut cc)
			}
			mut rec := new_sc_record_ptr(s)!
			defer {
				free_sc_record_ptr(mut rec)
			}
			rec.set_i64(1, iv)!
			rec.set_string(2, tv)!

			mut out := []u8{len: 64, init: u8(0)}
			defer {
				unsafe { out.free() }
			}
			out_before = bytes_to_hex_sc(out)
			n := schema_codec.encode_record_into(cc, rec, mut out)!
			hex := bytes_to_hex_sc(out[0..n])
			defer {
				unsafe { hex.free() }
			}
			out_after = bytes_to_hex_sc(out)

			mut dec := decode_sc_record_ptr(cc, out[0..n])!
			defer {
				free_sc_record_ptr(mut dec)
			}
			int_out = dec.get_i64(1) or { return error('missing decoded field 1') }
			lbl := dec.get_string_view(2) or { return error('missing decoded field 2') }
			text_out = '${hex}|${lbl}'
		}
		'cbor_golden' {
			iv := ctx.when_int(case_id, 'int_input')!
			tv := ctx.when_str(case_id, 'text_arg')!
			fv := decode_sc_f64(ctx.when_any(case_id, 'float_input')!)!
			fields := [
				schema.FieldSpec{
					id:          1
					name:        'val'
					kind:        .i64_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'label'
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
				unsafe { fields.free() }
			}
			mut s := must_sc_schema_ptr('CborGolden', fields)
			defer {
				free_sc_schema_ptr(mut s)
			}
			mut cc := compile_sc_ptr(s, .cbor_rfc8949, .canonical, .reject, lim)!
			defer {
				free_sc_compiled_ptr(mut cc)
			}
			mut rec := new_sc_record_ptr(s)!
			defer {
				free_sc_record_ptr(mut rec)
			}
			rec.set_i64(1, iv)!
			rec.set_string(2, tv)!
			rec.set_f64(3, fv)!

			mut out := []u8{len: 64, init: u8(0)}
			defer {
				unsafe { out.free() }
			}
			out_before = bytes_to_hex_sc(out)
			n := schema_codec.encode_record_into(cc, rec, mut out)!
			hex := bytes_to_hex_sc(out[0..n])
			defer {
				unsafe { hex.free() }
			}
			out_after = bytes_to_hex_sc(out)

			mut dec := decode_sc_record_ptr(cc, out[0..n])!
			defer {
				free_sc_record_ptr(mut dec)
			}
			int_out = dec.get_i64(1) or { return error('missing decoded field 1') }
			lbl := dec.get_string_view(2) or { return error('missing decoded field 2') }
			ratio := dec.get_f64(3) or { return error('missing decoded field 3') }
			if ratio != fv {
				return error('decoded float mismatch')
			}
			text_out = '${hex}|${lbl}'
		}
		'canonical_determinism' {
			fields_a := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .i64_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'b'
					kind:        .string_t
					requirement: .required
				},
			]
			fields_b := [
				schema.FieldSpec{
					id:          2
					name:        'b'
					kind:        .string_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .i64_t
					requirement: .required
				},
			]
			defer {
				unsafe {
					fields_a.free()
					fields_b.free()
				}
			}
			mut s_a := must_sc_schema_ptr('DetA', fields_a)
			mut s_b := must_sc_schema_ptr('DetB', fields_b)
			defer {
				free_sc_schema_ptr(mut s_a)
				free_sc_schema_ptr(mut s_b)
			}
			mut pb_cc_a := compile_sc_ptr(s_a, .protobuf_wire, .canonical, .reject, lim)!
			mut pb_cc_b := compile_sc_ptr(s_b, .protobuf_wire, .canonical, .reject, lim)!
			mut cb_cc_a := compile_sc_ptr(s_a, .cbor_rfc8949, .canonical, .reject, lim)!
			mut cb_cc_b := compile_sc_ptr(s_b, .cbor_rfc8949, .canonical, .reject, lim)!
			defer {
				free_sc_compiled_ptr(mut pb_cc_a)
				free_sc_compiled_ptr(mut pb_cc_b)
				free_sc_compiled_ptr(mut cb_cc_a)
				free_sc_compiled_ptr(mut cb_cc_b)
			}

			mut rec_a := new_sc_record_ptr(s_a)!
			mut rec_b := new_sc_record_ptr(s_b)!
			defer {
				free_sc_record_ptr(mut rec_a)
				free_sc_record_ptr(mut rec_b)
			}
			rec_a.set_i64(1, 42)!
			rec_a.set_string(2, 'ok')!
			rec_b.set_string(2, 'ok')!
			rec_b.set_i64(1, 42)!

			mut pb_out := []u8{len: 64, init: u8(0)}
			defer {
				unsafe { pb_out.free() }
			}
			out_before = bytes_to_hex_sc(pb_out)
			n_pb_a := schema_codec.encode_record_into(pb_cc_a, rec_a, mut pb_out)!
			out_after = bytes_to_hex_sc(pb_out)
			pb_b := schema_codec.encode_record(pb_cc_b, rec_b)!
			cb_a := schema_codec.encode_record(cb_cc_a, rec_a)!
			cb_b := schema_codec.encode_record(cb_cc_b, rec_b)!
			defer {
				unsafe {
					pb_b.free()
					cb_a.free()
					cb_b.free()
				}
			}
			bool_out = bytes.equal_bytes(pb_out[0..n_pb_a], pb_b)
			bool_sec = bytes.equal_bytes(cb_a, cb_b)
		}
		'unknown_field_policy' {
			mode := ctx.when_str(case_id, 'text_arg')!
			full_fields := [
				schema.FieldSpec{
					id:          1
					name:        'id'
					kind:        .i64_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'extra'
					kind:        .string_t
					requirement: .optional
				},
			]
			sub_fields := [
				schema.FieldSpec{
					id:          1
					name:        'id'
					kind:        .i64_t
					requirement: .required
				},
			]
			defer {
				unsafe {
					full_fields.free()
					sub_fields.free()
				}
			}
			mut s_full := must_sc_schema_ptr('Full', full_fields)
			mut s_sub := must_sc_schema_ptr('Sub', sub_fields)
			defer {
				free_sc_schema_ptr(mut s_full)
				free_sc_schema_ptr(mut s_sub)
			}
			mut cc_full := compile_sc_ptr(s_full, .protobuf_wire, .canonical, .reject,
				lim)!
			defer {
				free_sc_compiled_ptr(mut cc_full)
			}
			mut rec_full := new_sc_record_ptr(s_full)!
			defer {
				free_sc_record_ptr(mut rec_full)
			}
			rec_full.set_i64(1, 10)!
			rec_full.set_string(2, 'extra')!
			wire := schema_codec.encode_record(cc_full, rec_full)!
			defer {
				unsafe { wire.free() }
			}

			if mode == 'reject' {
				mut cc_rej := compile_sc_ptr(s_sub, .protobuf_wire, .canonical, .reject,
					lim)!
				defer {
					free_sc_compiled_ptr(mut cc_rej)
				}
				if mut rec_rej := decode_sc_record_ptr(cc_rej, wire) {
					free_sc_record_ptr(mut rec_rej)
				} else {
					ok = false
					err_code = '${errors.code_of(err)}'
					category = errors.code_name(errors.category_of(err))
					errors.destroy_error(err)
				}
			} else {
				mut cc_ign := compile_sc_ptr(s_sub, .protobuf_wire, .canonical, .ignore,
					lim)!
				mut cc_pres := compile_sc_ptr(s_sub, .protobuf_wire, .canonical, .preserve,
					lim)!
				defer {
					free_sc_compiled_ptr(mut cc_ign)
					free_sc_compiled_ptr(mut cc_pres)
				}
				mut rec_ign := decode_sc_record_ptr(cc_ign, wire)!
				defer {
					free_sc_record_ptr(mut rec_ign)
				}
				mut rec_pres := decode_sc_record_ptr(cc_pres, wire)!
				defer {
					free_sc_record_ptr(mut rec_pres)
				}
				int_out = i64(rec_ign.unknown_count())
				int_sec = i64(rec_pres.unknown_count())

				mut re_out := []u8{len: 64, init: u8(0)}
				defer {
					unsafe { re_out.free() }
				}
				out_before = bytes_to_hex_sc(re_out)
				n_re := schema_codec.encode_record_into(cc_pres, rec_pres, mut re_out)!
				out_after = bytes_to_hex_sc(re_out)
				mut rec_rt := decode_sc_record_ptr(cc_full, re_out[0..n_re])!
				defer {
					free_sc_record_ptr(mut rec_rt)
				}
				ext := rec_rt.get_string_view(2) or { '' }
				bool_out = (ext == 'extra')
			}
		}
		'missing_required' {
			fields := [
				schema.FieldSpec{
					id:          1
					name:        'req'
					kind:        .i64_t
					requirement: .required
				},
			]
			defer {
				unsafe { fields.free() }
			}
			mut s := must_sc_schema_ptr('ReqOnly', fields)
			defer {
				free_sc_schema_ptr(mut s)
			}
			mut cc := compile_sc_ptr(s, .protobuf_wire, .canonical, .reject, lim)!
			defer {
				free_sc_compiled_ptr(mut cc)
			}
			mut rec := new_sc_record_ptr(s)!
			defer {
				free_sc_record_ptr(mut rec)
			}
			if bad := schema_codec.encode_record(cc, rec) {
				unsafe { bad.free() }
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'cbor_non_canonical_indef' {
			samples_any := ctx.when_any(case_id, 'samples')!
			samples := decode_sc_u8_samples(samples_any)!
			defer {
				unsafe { samples.free() }
			}
			fields := [
				schema.FieldSpec{
					id:          1
					name:        'x'
					kind:        .i64_t
					requirement: .optional
				},
			]
			defer {
				unsafe { fields.free() }
			}
			mut s := must_sc_schema_ptr('CborIndef', fields)
			defer {
				free_sc_schema_ptr(mut s)
			}
			mut cc := compile_sc_ptr(s, .cbor_rfc8949, .canonical, .reject, lim)!
			defer {
				free_sc_compiled_ptr(mut cc)
			}
			if mut rec := decode_sc_record_ptr(cc, samples) {
				free_sc_record_ptr(mut rec)
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'protobuf_group_wire' {
			samples_any := ctx.when_any(case_id, 'samples')!
			samples := decode_sc_u8_samples(samples_any)!
			defer {
				unsafe { samples.free() }
			}
			fields := [
				schema.FieldSpec{
					id:          1
					name:        'x'
					kind:        .i64_t
					requirement: .optional
				},
			]
			defer {
				unsafe { fields.free() }
			}
			mut s := must_sc_schema_ptr('PbGroup', fields)
			defer {
				free_sc_schema_ptr(mut s)
			}
			mut cc := compile_sc_ptr(s, .protobuf_wire, .canonical, .reject, lim)!
			defer {
				free_sc_compiled_ptr(mut cc)
			}
			if mut rec := decode_sc_record_ptr(cc, samples) {
				free_sc_record_ptr(mut rec)
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'migration_forbid_lossy' {
			src_fields := [
				schema.FieldSpec{
					id:          1
					name:        'id'
					kind:        .i64_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'old'
					kind:        .string_t
					requirement: .optional
				},
			]
			dst_fields := [
				schema.FieldSpec{
					id:          1
					name:        'id'
					kind:        .i64_t
					requirement: .required
				},
			]
			defer {
				unsafe {
					src_fields.free()
					dst_fields.free()
				}
			}
			mut s_src := must_sc_schema_ptr('MigSrc', src_fields)
			mut s_dst := must_sc_schema_ptr('MigDst', dst_fields)
			defer {
				free_sc_schema_ptr(mut s_src)
				free_sc_schema_ptr(mut s_dst)
			}
			if mut mig := plan_sc_migration_ptr(s_src, s_dst, .forbid_lossy, .allow_widening) {
				free_sc_migration_ptr(mut mig)
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'migration_default_and_struct' {
			src_fields := [
				schema.FieldSpec{
					id:          1
					name:        'id'
					kind:        .i32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'dropped'
					kind:        .string_t
					requirement: .optional
				},
			]
			dst_fields := [
				schema.FieldSpec{
					id:          1
					name:        'id'
					kind:        .i64_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          3
					name:        'added'
					kind:        .i64_t
					requirement: .required
					default_val: schema.ScalarDefault{
						kind:  .i64_val
						i64_v: 99
					}
				},
			]
			defer {
				unsafe {
					src_fields.free()
					dst_fields.free()
				}
			}
			mut s_src := must_sc_schema_ptr('MigSrc2', src_fields)
			mut s_dst := must_sc_schema_ptr('MigDst2', dst_fields)
			defer {
				free_sc_schema_ptr(mut s_src)
				free_sc_schema_ptr(mut s_dst)
			}
			mut mig := plan_sc_migration_ptr(s_src, s_dst, .allow_lossy, .allow_widening)!
			defer {
				free_sc_migration_ptr(mut mig)
			}
			mut old_rec := new_sc_record_ptr(s_src)!
			defer {
				free_sc_record_ptr(mut old_rec)
			}
			old_rec.set_i64(1, 7)!
			old_rec.set_string(2, 'bye')!

			mut new_rec := apply_sc_migration_ptr(mig, old_rec)!
			defer {
				free_sc_record_ptr(mut new_rec)
			}
			int_out = new_rec.get_i64(3) or { return error('missing materialized default field 3') }

			mut cc_dst := compile_sc_ptr(s_dst, .protobuf_wire, .canonical, .reject, lim)!
			defer {
				free_sc_compiled_ptr(mut cc_dst)
			}
			mut out := []u8{len: 64, init: u8(0)}
			defer {
				unsafe { out.free() }
			}
			out_before = bytes_to_hex_sc(out)
			_ := schema_codec.encode_record_into(cc_dst, new_rec, mut out)!
			out_after = bytes_to_hex_sc(out)

			st := DriftMigrationStruct{
				id:    7
				added: int_out
			}
			wire := schema_codec.encode_struct(cc_dst, st)!
			defer {
				unsafe { wire.free() }
			}
			st_rt := schema_codec.decode_struct[DriftMigrationStruct](cc_dst, wire)!
			bool_out = (st_rt.id == st.id && st_rt.added == st.added)
		}
		else {
			return error('unsupported operation: ${op}')
		}
	}

	if out_before != out_after {
		observed_writes << 'out'
	}

	mut out_frame := map[string]json2.Any{}
	out_frame['before'] = json2.Any(out_before)
	out_frame['after'] = json2.Any(out_after)
	mut frame_map := map[string]json2.Any{}
	frame_map['out'] = json2.Any(out_frame)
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
	obs_map['int_secondary'] = json2.Any(int_sec)
	obs_map['bool_output'] = json2.Any(bool_out)
	obs_map['bool_secondary'] = json2.Any(bool_sec)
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

fn test_codec_schema_codec_contract() ! {
	cases := [
		'protobuf-wire-golden-encode-and-decode',
		'cbor-rfc8949-canonical-golden-with-binary16-float',
		'canonical-encoding-order-independent',
		'unknown-field-reject-policy',
		'unknown-field-ignore-and-preserve-reencode',
		'missing-required-field-rejected',
		'cbor-indefinite-length-rejected-in-canonical',
		'protobuf-group-wire-type-rejected',
		'migration-forbid-lossy-rejected',
		'migration-allow-lossy-materializes-default-and-struct-roundtrip',
	]
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'codec-schema-codec'
		test:     'tools.drift.tests.codec_schema_codec_drift_test#test_codec_schema_codec_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_codec_schema_codec_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
