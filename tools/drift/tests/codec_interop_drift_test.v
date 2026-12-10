module main

import base.errors
import codec.interop
import codec.schema
import drift_v
import x.json2

struct DriftFreeRecord {
mut:
	calls int
}

fn drift_free_callback(ptr voidptr, len u64, ctx voidptr) {
	_ = ptr
	_ = len
	if ctx != unsafe { nil } {
		mut rec := unsafe { &DriftFreeRecord(ctx) }
		rec.calls++
	}
}

fn drift_call_add_i32(args &interop.AbiArg, argc i32, out &interop.AbiArg, ctx voidptr) i32 {
	_ = ctx
	if argc != 2 || args == unsafe { nil } || out == unsafe { nil } {
		return i32(interop.AbiStatus.invalid_input)
	}
	a := unsafe { args[0] }.as_i32() or {
		errors.destroy_error(err)
		return i32(interop.AbiStatus.invalid_input)
	}
	b := unsafe { args[1] }.as_i32() or {
		errors.destroy_error(err)
		return i32(interop.AbiStatus.invalid_input)
	}
	unsafe {
		*out = interop.arg_i32(a + b)
	}
	return i32(interop.AbiStatus.ok)
}

fn fmt_u8_slice(vals []u8) string {
	mut parts := []string{cap: vals.len}
	defer {
		unsafe {
			parts.free()
		}
	}
	for v in vals {
		parts << '${v}'
	}
	return parts.join(',')
}

fn run_codec_interop_case(mut ctx drift_v.DriftContext, case_id string) ! {
	op := ctx.when_str(case_id, 'operation')!
	mut ok := true
	mut err_code := ''
	mut category := ''
	mut int_out := i64(0)
	mut int_sec := i64(0)
	mut bool_out := false
	mut bool_sec := false
	mut text_out := ''
	mut observed_writes := []string{}
	mut out_before := 'empty'
	mut out_after := 'empty'
	mut free_before := '0'
	mut free_after := '0'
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
			if free_before != '0' {
				free_before.free()
			}
			if free_after != '0' {
				free_after.free()
			}
		}
	}

	match op {
		'abi_compat' {
			h := u64(0x1122334455667788)
			p := interop.new_abi_version(1, 2, 0, h)!
			c_ok := interop.new_abi_version(1, 1, 0, h)!
			c_bad := interop.new_abi_version(1, 3, 0, h)!
			bool_out = p.compatible(c_ok)
			bool_sec = p.compatible(c_bad)
		}
		'abi_high_bit_mismatch' {
			h1 := u64(0x80000000cafe1234)
			h2 := h1 ^ (u64(1) << 63)
			p := interop.new_abi_version(1, 2, 0, h1)!
			c := interop.new_abi_version(1, 1, 0, h2)!
			if _ := p.check_compatible(c) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'c_abi_layout_golden' {
			lim := schema.SchemaLimits{
				max_fields:     16
				max_name_bytes: 64
			}
			ver := schema.SchemaVersion{
				major: 1
			}
			fields := [
				schema.FieldSpec{
					id:          3
					name:        'c'
					kind:        .i32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u8_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'b'
					kind:        .u64_t
					requirement: .required
				},
			]
			defer {
				unsafe { fields.free() }
			}
			mut s := schema.new_schema('Golden', ver, fields, lim)!
			defer {
				s.destroy()
			}
			mut lay := interop.c_abi_layout(&s)!
			defer {
				lay.destroy()
			}
			int_out = i64(lay.size_bytes())
			int_sec = i64(lay.alignment())
			o0 := lay.field_offset(0)!
			o1 := lay.field_offset(1)!
			o2 := lay.field_offset(2)!
			h_hex := '${lay.layout_hash():016x}'
			defer {
				unsafe { h_hex.free() }
			}
			text_out = '${o0},${o1},${o2}|${h_hex}'
		}
		'c_abi_layout_string_rejected' {
			lim := schema.SchemaLimits{
				max_fields:     16
				max_name_bytes: 64
			}
			ver := schema.SchemaVersion{
				major: 1
			}
			fields := [
				schema.FieldSpec{
					id:          1
					name:        'name'
					kind:        .string_t
					requirement: .required
				},
			]
			defer {
				unsafe { fields.free() }
			}
			mut s := schema.new_schema('StrSchema', ver, fields, lim)!
			defer {
				s.destroy()
			}
			if mut bad_lay := interop.c_abi_layout(&s) {
				bad_lay.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'foreign_buffer_once' {
			observed_writes << 'out'
			observed_writes << 'foreign_free'
			mut rec := DriftFreeRecord{}
			mut raw := [u8(`h`), `i`, `!`]
			mut dst := []u8{len: 3}
			defer {
				unsafe {
					raw.free()
					dst.free()
				}
			}
			mut fb := interop.adopt_foreign_buffer(raw.data, 3, drift_free_callback, &rec,
				64)!
			_ = fb.copy_into(mut dst)!
			fb.close()
			fb.close()
			fb.destroy()
			int_out = i64(rec.calls)
			bool_out = fb.is_closed()
			if _ := fb.as_slice() {
			} else {
				text_out = '${errors.code_of(err)}'
				errors.destroy_error(err)
			}
		}
		'foreign_buffer_nil_free' {
			mut rec := DriftFreeRecord{}
			mut raw := [u8(1), 2, 3]
			defer {
				unsafe { raw.free() }
			}
			free_before = '${rec.calls}'
			if mut fb := interop.adopt_foreign_buffer(raw.data, 3, unsafe { interop.ForeignFreeFn(nil) },
				&rec, 64)
			{
				fb.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			free_after = '${rec.calls}'
		}
		'load_without_ack' {
			if mut h := interop.load_native_trusted('/nonexistent_codec_drift.so', interop.TrustBoundaryOptions{
				acknowledge_untrusted_code_not_isolated: false
			})
			{
				h.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'load_missing_lib' {
			if mut h := interop.load_native_trusted('/nonexistent_codec_drift_missing.so',
				interop.TrustBoundaryOptions{
					acknowledge_untrusted_code_not_isolated: true
				})
			{
				h.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'c_nul_interior_rejected' {
			src := [u8(`a`), 0, `b`]
			mut dst := [u8(`A`), `A`, `A`, `A`]
			defer {
				unsafe {
					src.free()
					dst.free()
				}
			}
			out_before = fmt_u8_slice(dst)
			if _ := interop.to_c_nul_terminated_into(src, mut dst) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			out_after = fmt_u8_slice(dst)
			text_out = dst.bytestr()
		}
		'call_frame_roundtrip' {
			observed_writes << 'out'
			a := i32(ctx.when_int(case_id, 'int_input')!)
			b := i32(ctx.when_int(case_id, 'int_arg')!)
			mut cf := interop.new_call_frame(4)!
			defer {
				cf.destroy()
			}
			cf.push(interop.arg_i32(a))!
			cf.push(interop.arg_i32(b))!
			res := cf.call(drift_call_add_i32, unsafe { nil })!
			int_out = i64(res.as_i32()!)

			e_inv := errors.new_literal(1, .invalid_input, 'inv')
			e_lim := errors.new_literal(2, .limit_exceeded, 'lim')
			e_can := errors.new_literal(3, .canceled, 'can')
			e_tmo := errors.new_literal(4, .timeout, 'tmo')
			s_inv := i32(interop.status_from_error(e_inv))
			s_lim := i32(interop.status_from_error(e_lim))
			s_can := i32(interop.status_from_error(e_can))
			s_tmo := i32(interop.status_from_error(e_tmo))
			errors.destroy_error(e_inv)
			errors.destroy_error(e_lim)
			errors.destroy_error(e_can)
			errors.destroy_error(e_tmo)
			text_out = '${s_inv}|${s_lim}|${s_can}|${s_tmo}'
		}
		else {
			return error('unsupported operation: ${op}')
		}
	}

	if observed_writes.len < 2 {
		mut frame_map := map[string]json2.Any{}
		if 'out' !in observed_writes {
			mut out_frame := map[string]json2.Any{}
			out_frame['before'] = json2.Any(out_before)
			out_frame['after'] = json2.Any(out_after)
			frame_map['out'] = json2.Any(out_frame)
		}
		if 'foreign_free' !in observed_writes {
			mut free_frame := map[string]json2.Any{}
			free_frame['before'] = json2.Any(free_before)
			free_frame['after'] = json2.Any(free_after)
			frame_map['foreign_free'] = json2.Any(free_frame)
		}
		frame_json := json2.Any(frame_map).json_str()
		defer {
			unsafe { frame_json.free() }
		}
		ctx.check_frame(case_id, frame_json)!
	}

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

fn test_codec_interop_contract() ! {
	cases := [
		'abi-version-directional-minor-compatibility',
		'abi-version-high-bit-layout-hash-mismatch-rejected',
		'c-abi-layout-golden-offsets-and-fnv1a-hash',
		'c-abi-layout-rejects-v-managed-string-field',
		'foreign-buffer-matching-free-called-once-and-post-close-rejected',
		'foreign-buffer-nil-free-fn-rejected',
		'load-native-trusted-requires-non-isolation-ack',
		'load-native-trusted-missing-library-fails-cleanly',
		'c-nul-terminated-rejects-interior-nul-atomically',
		'call-frame-zero-unwind-c-abi-arg-roundtrip',
	]
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'codec-interop'
		test:     'tools.drift.tests.codec_interop_drift_test#test_codec_interop_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_codec_interop_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
