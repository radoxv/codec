module main

import base.errors
import base.validate
import codec.schema
import drift_v
import x.json2

struct ReflectSample {
	sensor_id u64  @[schema.FieldId: 10]
	reading   f64  @[schema.FieldId: 20]
	active    bool @[schema.FieldId: 30]
}

fn default_schema_limits() schema.SchemaLimits {
	return schema.SchemaLimits{
		max_fields:     32
		max_name_bytes: 64
	}
}

fn default_schema_version() schema.SchemaVersion {
	return schema.SchemaVersion{
		major: 1
		minor: 0
		patch: 0
	}
}

fn fmt_report_snapshot(rep &validate.Report) string {
	return 'len=${rep.len()},valid=${rep.is_valid()}'
}

fn run_codec_schema_case(mut ctx drift_v.DriftContext, case_id string) ! {
	op := ctx.when_str(case_id, 'operation')!
	lim := default_schema_limits()
	ver := default_schema_version()
	mut ok := true
	mut err_code := ''
	mut category := ''
	mut int_out := i64(0)
	mut bool_out := false
	mut bool_sec := false
	mut text_out := ''
	mut observed_writes := []string{cap: 1}
	mut vrep := validate.new_report(16)!
	mut report_before := fmt_report_snapshot(&vrep)
	mut report_after := ''
	defer {
		vrep.destroy()
		unsafe {
			if ctx.in_mutation && observed_writes.cap > 0 {
				observed_writes.free()
			}
			report_before.free()
			if report_after != '' {
				report_after.free()
			}
		}
	}

	match op {
		'fingerprint_golden' {
			f1 := schema.FieldSpec{
				id:          1
				name:        'sensor_id'
				kind:        .u64_t
				requirement: .required
			}
			f2 := schema.FieldSpec{
				id:          2
				name:        'reading'
				kind:        .f64_t
				requirement: .required
			}
			specs1 := [f1, f2]
			specs2 := [f2, f1]
			defer {
				unsafe {
					specs1.free()
					specs2.free()
				}
			}
			mut s1 := schema.new_schema('Reading', ver, specs1, lim)!
			defer {
				s1.destroy()
			}
			mut s2 := schema.new_schema('Reading', ver, specs2, lim)!
			defer {
				s2.destroy()
			}
			hex1 := s1.fingerprint_hex()!
			defer {
				unsafe { hex1.free() }
			}
			hex2 := s2.fingerprint_hex()!
			defer {
				unsafe { hex2.free() }
			}
			bool_out = hex1 == hex2
			text_out = hex1.clone()
		}
		'reflect_explicit_ids' {
			mut s := schema.of[ReflectSample]('ReflectSample', ver, .explicit_attr_only,
				lim)!
			defer {
				s.destroy()
			}
			count := s.field_count()
			int_out = i64(count)
			mut parts := []string{cap: count}
			defer {
				unsafe { parts.free() }
			}
			for i in 0 .. count {
				fv := s.field_at(i)!
				parts << '${fv.id}:${fv.name}'
			}
			text_out = parts.join('|')
		}
		'reject_zero_id' {
			specs := [
				schema.FieldSpec{
					id:          0
					name:        'bad'
					kind:        .u32_t
					requirement: .required
				},
			]
			defer {
				unsafe { specs.free() }
			}
			if mut s := schema.new_schema('BadZero', ver, specs, lim) {
				s.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'reject_duplicate_id' {
			specs := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          1
					name:        'b'
					kind:        .u32_t
					requirement: .required
				},
			]
			defer {
				unsafe { specs.free() }
			}
			if mut s := schema.new_schema('BadDupId', ver, specs, lim) {
				s.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'reject_duplicate_name' {
			specs := [
				schema.FieldSpec{
					id:          1
					name:        'dup'
					kind:        .u32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'dup'
					kind:        .u64_t
					requirement: .required
				},
			]
			defer {
				unsafe { specs.free() }
			}
			if mut s := schema.new_schema('BadDupName', ver, specs, lim) {
				s.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'compat_new_required' {
			flag_any := ctx.when_any(case_id, 'flag')!
			if flag_any !is bool {
				return error('expected bool flag')
			}
			old_specs := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u32_t
					requirement: .required
				},
			]
			new_specs := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'b'
					kind:        .i32_t
					requirement: .required
				},
			]
			defer {
				unsafe {
					old_specs.free()
					new_specs.free()
				}
			}
			mut old_s := schema.new_schema('Ev', ver, old_specs, lim)!
			defer {
				old_s.destroy()
			}
			mut new_s := schema.new_schema('Ev', schema.SchemaVersion{ major: 1, minor: 1, patch: 0 },
				new_specs, lim)!
			defer {
				new_s.destroy()
			}
			mut rep := new_s.compatible(&old_s, .backward, .exact_only)!
			defer {
				rep.destroy()
			}
			bool_out = rep.is_compatible()
			int_out = i64(rep.issue_count())
		}
		'compat_new_optional_and_default' {
			old_specs := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u32_t
					requirement: .required
				},
			]
			opt_specs := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'b'
					kind:        .i32_t
					requirement: .optional
				},
			]
			def_specs := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'b'
					kind:        .i32_t
					requirement: .required
					default_val: schema.ScalarDefault{
						kind:  .i64_val
						i64_v: 42
					}
				},
			]
			defer {
				unsafe {
					old_specs.free()
					opt_specs.free()
					def_specs.free()
				}
			}
			mut old_s := schema.new_schema('Ev', ver, old_specs, lim)!
			defer {
				old_s.destroy()
			}
			mut opt_s := schema.new_schema('Ev', schema.SchemaVersion{ major: 1, minor: 1, patch: 0 },
				opt_specs, lim)!
			defer {
				opt_s.destroy()
			}
			mut def_s := schema.new_schema('Ev', schema.SchemaVersion{ major: 1, minor: 2, patch: 0 },
				def_specs, lim)!
			defer {
				def_s.destroy()
			}
			mut rep1 := opt_s.compatible(&old_s, .backward, .exact_only)!
			defer {
				rep1.destroy()
			}
			mut rep2 := def_s.compatible(&old_s, .backward, .exact_only)!
			defer {
				rep2.destroy()
			}
			bool_out = rep1.is_compatible()
			bool_sec = rep2.is_compatible()
		}
		'compat_drop_required' {
			old_specs := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'b'
					kind:        .i32_t
					requirement: .required
				},
			]
			new_specs := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u32_t
					requirement: .required
				},
			]
			defer {
				unsafe {
					old_specs.free()
					new_specs.free()
				}
			}
			mut old_s := schema.new_schema('Ev', ver, old_specs, lim)!
			defer {
				old_s.destroy()
			}
			mut new_s := schema.new_schema('Ev', schema.SchemaVersion{ major: 1, minor: 1, patch: 0 },
				new_specs, lim)!
			defer {
				new_s.destroy()
			}
			mut rep := new_s.compatible(&old_s, .forward, .exact_only)!
			defer {
				rep.destroy()
			}
			bool_out = rep.is_compatible()
			int_out = i64(rep.issue_count())
		}
		'compat_widening_asymmetry' {
			old_specs := [
				schema.FieldSpec{
					id:          1
					name:        'v'
					kind:        .i32_t
					requirement: .required
				},
			]
			new_specs := [
				schema.FieldSpec{
					id:          1
					name:        'v'
					kind:        .i64_t
					requirement: .required
				},
			]
			defer {
				unsafe {
					old_specs.free()
					new_specs.free()
				}
			}
			mut old_s := schema.new_schema('Ev', ver, old_specs, lim)!
			defer {
				old_s.destroy()
			}
			mut new_s := schema.new_schema('Ev', schema.SchemaVersion{ major: 1, minor: 1, patch: 0 },
				new_specs, lim)!
			defer {
				new_s.destroy()
			}
			mut rep_back := new_s.compatible(&old_s, .backward, .allow_widening)!
			defer {
				rep_back.destroy()
			}
			mut rep_fwd := new_s.compatible(&old_s, .forward, .allow_widening)!
			defer {
				rep_fwd.destroy()
			}
			bool_out = rep_back.is_compatible()
			bool_sec = rep_fwd.is_compatible()
		}
		'diff_and_validate_report' {
			old_specs := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'b'
					kind:        .i32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          3
					name:        'c'
					kind:        .bool_t
					requirement: .optional
				},
			]
			new_specs := [
				schema.FieldSpec{
					id:          1
					name:        'a'
					kind:        .u32_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          2
					name:        'b'
					kind:        .i64_t
					requirement: .required
				},
				schema.FieldSpec{
					id:          4
					name:        'd'
					kind:        .string_t
					requirement: .optional
				},
			]
			defer {
				unsafe {
					old_specs.free()
					new_specs.free()
				}
			}
			mut old_s := schema.new_schema('DiffEv', ver, old_specs, lim)!
			defer {
				old_s.destroy()
			}
			mut new_s := schema.new_schema('DiffEv', schema.SchemaVersion{ major: 1, minor: 1, patch: 0 },
				new_specs, lim)!
			defer {
				new_s.destroy()
			}
			mut d := new_s.diff(&old_s)!
			defer {
				d.destroy()
			}
			text_out = '${d.added_ids().len}|${d.removed_ids().len}|${d.changed_ids().len}'
			schema.validate_schema_report(&new_s, mut vrep)!
			int_out = i64(vrep.len())
			observed_writes << 'report'
		}
		else {
			return error('unsupported operation: ${op}')
		}
	}

	report_after = fmt_report_snapshot(&vrep)
	mut rep_frame := map[string]json2.Any{}
	rep_frame['before'] = json2.Any(report_before)
	rep_frame['after'] = json2.Any(report_after)
	mut frame_map := map[string]json2.Any{}
	frame_map['report'] = json2.Any(rep_frame)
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

fn test_codec_schema_contract() ! {
	cases := [
		'fingerprint-golden-sha256-and-permutation-invariance',
		'reflect-of-struct-explicit-field-ids',
		'zero-field-id-rejected',
		'duplicate-field-id-rejected',
		'duplicate-field-name-rejected',
		'backward-compat-rejects-new-required-without-default',
		'backward-compat-allows-new-optional-or-defaulted-field',
		'forward-compat-rejects-removing-required-field',
		'widening-backward-allowed-but-forward-rejected',
		'schema-diff-and-validate-report',
	]
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'codec-schema'
		test:     'tools.drift.tests.codec_schema_drift_test#test_codec_schema_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_codec_schema_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
