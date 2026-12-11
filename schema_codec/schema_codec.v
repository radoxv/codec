// Module schema_codec provides schema-driven Protobuf binary wire and CBOR
// (RFC 8949 Section 4.2) codecs, deterministic canonical encoding, explicit
// unknown-field handling, and explicit schema migrations.
module schema_codec

import base.errors
import codec
import codec.schema
import kernels.bytes
import math

pub const err_invalid_policy = 30301
pub const err_invalid_limits = 30302
pub const err_uninitialized = 30303
pub const err_schema_invalid = 30304
pub const err_missing_required = 30305
pub const err_type_mismatch = 30306
pub const err_unknown_field = 30307
pub const err_corrupt_wire = 30308
pub const err_limit_exceeded = 30309
pub const err_buffer_too_small = 30310
pub const err_duplicate_field = 30311
pub const err_non_canonical = 30312
pub const err_lossy_forbidden = 30313
pub const err_incompatible_migration = 30314
pub const err_invalid_utf8 = 30315

// WireFormat selects the wire encoding format. Zero value .unset fails closed.
pub enum WireFormat {
	unset
	protobuf_wire
	cbor_rfc8949
}

// UnknownFieldPolicy controls handling of unknown wire fields on decode/re-encode.
pub enum UnknownFieldPolicy {
	unset
	reject
	ignore
	preserve
}

// DeterminismPolicy controls canonical ordering and minimal encoding enforcement.
pub enum DeterminismPolicy {
	unset
	standard
	canonical
}

// LossyPolicy controls whether schema migrations may drop source fields.
pub enum LossyPolicy {
	unset
	forbid_lossy
	allow_lossy
}

// UnknownFieldView is a non-owning view of a preserved unknown wire field.
pub struct UnknownFieldView {
pub:
	source_format WireFormat
	field_id      u32
	wire_type     u8
	raw           []u8
}

struct FieldMeta {
	id          u32
	kind        schema.FieldKind
	requirement schema.FieldRequirement
	default_val schema.ScalarDefault
	max_bytes   u64
}

struct CompiledField {
	id          u32
	name        string
	kind        schema.FieldKind
	requirement schema.FieldRequirement
	default_val schema.ScalarDefault
	max_bytes   u64
}

struct RecordValue {
mut:
	is_set  bool
	bool_v  bool
	i64_v   i64
	u64_v   u64
	f64_v   f64
	bytes_v []u8
	str_v   string
}

struct OwnedUnknownField {
	source_format WireFormat
	field_id      u32
	wire_type     u8
mut:
	raw []u8
}

// Record is a single-owner schema-tagged field collection bound to a schema fingerprint.
// Call destroy() idempotently under -gc none.
pub struct Record {
mut:
	initialized bool
	fingerprint [32]u8
	fields      []FieldMeta
	values      []RecordValue
	unknowns    []OwnedUnknownField
}

// CompiledCodec is a single-owner compiled wire codec for a validated Schema.
// Call destroy() idempotently under -gc none.
pub struct CompiledCodec {
	format      WireFormat
	determinism DeterminismPolicy
	unknown     UnknownFieldPolicy
	limits      codec.Limits
	fingerprint [32]u8
mut:
	initialized bool
	fields      []CompiledField
}

fn find_field_meta_index(fields []FieldMeta, id u32) int {
	if id == 0 || fields.len == 0 {
		return -1
	}
	mut lo := 0
	mut hi := fields.len - 1
	for lo <= hi {
		mid := lo + (hi - lo) / 2
		fid := fields[mid].id
		if fid == id {
			return mid
		}
		if fid < id {
			lo = mid + 1
		} else {
			if mid == 0 {
				break
			}
			hi = mid - 1
		}
	}
	return -1
}

fn find_compiled_field_index(fields []CompiledField, id u32) int {
	if id == 0 || fields.len == 0 {
		return -1
	}
	mut lo := 0
	mut hi := fields.len - 1
	for lo <= hi {
		mid := lo + (hi - lo) / 2
		fid := fields[mid].id
		if fid == id {
			return mid
		}
		if fid < id {
			lo = mid + 1
		} else {
			if mid == 0 {
				break
			}
			hi = mid - 1
		}
	}
	return -1
}

fn find_compiled_field_by_name(fields []CompiledField, name string) int {
	for i := 0; i < fields.len; i++ {
		if fields[i].name == name {
			return i
		}
	}
	return -1
}

@[inline]
fn is_signed_int_kind(k schema.FieldKind) bool {
	return k == .i8_t || k == .i16_t || k == .i32_t || k == .i64_t
}

@[inline]
fn is_unsigned_int_kind(k schema.FieldKind) bool {
	return k == .u8_t || k == .u16_t || k == .u32_t || k == .u64_t
}

fn check_signed_range(k schema.FieldKind, v i64) bool {
	return match k {
		.i8_t { v >= -128 && v <= 127 }
		.i16_t { v >= -32768 && v <= 32767 }
		.i32_t { v >= -2147483648 && v <= 2147483647 }
		.i64_t { true }
		else { false }
	}
}

fn check_unsigned_range(k schema.FieldKind, v u64) bool {
	return match k {
		.u8_t { v <= 255 }
		.u16_t { v <= 65535 }
		.u32_t { v <= 4294967295 }
		.u64_t { true }
		else { false }
	}
}

fn check_f32_finite_range(v f64) bool {
	if math.is_nan(v) || math.is_inf(v, 0) {
		return true
	}
	return v >= -3.4028234663852886e+38 && v <= 3.4028234663852886e+38
}

// new_record constructs an empty Record bound to schema s.
pub fn new_record(s &schema.Schema) !Record {
	if !s.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized schema')
	}
	fp := s.fingerprint() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return errors.new_literal(err_schema_invalid, .invalid_input, 'failed to fingerprint schema')
	}
	n := s.field_count()
	mut fields := []FieldMeta{cap: n}
	for i := 0; i < n; i++ {
		fv := s.field_at(i) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			if fields.cap > 0 {
				unsafe { fields.free() }
			}
			return errors.new_literal(err_schema_invalid, .invalid_input, 'failed to read schema field')
		}
		fields << FieldMeta{
			id:          fv.id
			kind:        fv.kind
			requirement: fv.requirement
			default_val: fv.default_val
			max_bytes:   fv.max_bytes
		}
	}
	values := []RecordValue{len: n}
	return Record{
		initialized: true
		fingerprint: fp
		fields:      fields
		values:      values
	}
}

fn new_record_from_compiled(c &CompiledCodec, unk_cap int) Record {
	n := c.fields.len
	mut fields := []FieldMeta{cap: n}
	for i := 0; i < n; i++ {
		cf := c.fields[i]
		fields << FieldMeta{
			id:          cf.id
			kind:        cf.kind
			requirement: cf.requirement
			default_val: cf.default_val
			max_bytes:   cf.max_bytes
		}
	}
	values := []RecordValue{len: n}
	unknowns := if unk_cap > 0 { []OwnedUnknownField{cap: unk_cap} } else { []OwnedUnknownField{} }
	return Record{
		initialized: true
		fingerprint: c.fingerprint
		fields:      fields
		values:      values
		unknowns:    unknowns
	}
}

// is_valid reports whether the Record is initialized.
pub fn (r &Record) is_valid() bool {
	return r.initialized
}

// schema_fingerprint returns the bound schema's SHA-256 fingerprint.
pub fn (r &Record) schema_fingerprint() [32]u8 {
	return r.fingerprint
}

// has reports whether field_id is present and set in the Record.
pub fn (r &Record) has(field_id u32) bool {
	if !r.initialized {
		return false
	}
	idx := find_field_meta_index(r.fields, field_id)
	if idx < 0 {
		return false
	}
	return r.values[idx].is_set
}

// set_bool sets a bool_t field.
pub fn (mut r Record) set_bool(field_id u32, v bool) ! {
	if !r.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized record')
	}
	idx := find_field_meta_index(r.fields, field_id)
	if idx < 0 {
		return errors.new_literal(err_unknown_field, .invalid_input, 'unknown field id')
	}
	if r.fields[idx].kind != .bool_t {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'field is not bool_t')
	}
	r.values[idx].is_set = true
	r.values[idx].bool_v = v
}

// set_i64 sets a signed integer field (i8_t..i64_t) with bit-width range checking.
pub fn (mut r Record) set_i64(field_id u32, v i64) ! {
	if !r.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized record')
	}
	idx := find_field_meta_index(r.fields, field_id)
	if idx < 0 {
		return errors.new_literal(err_unknown_field, .invalid_input, 'unknown field id')
	}
	k := r.fields[idx].kind
	if !is_signed_int_kind(k) {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'field is not signed integer')
	}
	if !check_signed_range(k, v) {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'signed integer out of field width range')
	}
	r.values[idx].is_set = true
	r.values[idx].i64_v = v
}

// set_u64 sets an unsigned integer field (u8_t..u64_t) with bit-width range checking.
pub fn (mut r Record) set_u64(field_id u32, v u64) ! {
	if !r.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized record')
	}
	idx := find_field_meta_index(r.fields, field_id)
	if idx < 0 {
		return errors.new_literal(err_unknown_field, .invalid_input, 'unknown field id')
	}
	k := r.fields[idx].kind
	if !is_unsigned_int_kind(k) {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'field is not unsigned integer')
	}
	if !check_unsigned_range(k, v) {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'unsigned integer out of field width range')
	}
	r.values[idx].is_set = true
	r.values[idx].u64_v = v
}

// set_f64 sets a floating-point field (f32_t or f64_t).
pub fn (mut r Record) set_f64(field_id u32, v f64) ! {
	if !r.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized record')
	}
	idx := find_field_meta_index(r.fields, field_id)
	if idx < 0 {
		return errors.new_literal(err_unknown_field, .invalid_input, 'unknown field id')
	}
	k := r.fields[idx].kind
	if k != .f32_t && k != .f64_t {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'field is not float')
	}
	if k == .f32_t && !check_f32_finite_range(v) {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'f64 value out of f32 range')
	}
	r.values[idx].is_set = true
	r.values[idx].f64_v = if k == .f32_t { f64(f32(v)) } else { v }
}

// set_bytes clones v into a bytes_t field, freeing any prior owned value.
pub fn (mut r Record) set_bytes(field_id u32, v []u8) ! {
	if !r.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized record')
	}
	idx := find_field_meta_index(r.fields, field_id)
	if idx < 0 {
		return errors.new_literal(err_unknown_field, .invalid_input, 'unknown field id')
	}
	f := r.fields[idx]
	if f.kind != .bytes_t {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'field is not bytes_t')
	}
	if f.max_bytes > 0 && u64(v.len) > f.max_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'bytes length exceeds field max_bytes')
	}
	cloned := if v.len > 0 { v.clone() } else { []u8{} }
	if r.values[idx].is_set && r.values[idx].bytes_v.cap > 0 {
		unsafe { r.values[idx].bytes_v.free() }
	}
	r.values[idx].is_set = true
	r.values[idx].bytes_v = cloned
}

// set_string validates UTF-8 and max_bytes, then clones v into a string_t field.
pub fn (mut r Record) set_string(field_id u32, v string) ! {
	if !r.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized record')
	}
	idx := find_field_meta_index(r.fields, field_id)
	if idx < 0 {
		return errors.new_literal(err_unknown_field, .invalid_input, 'unknown field id')
	}
	f := r.fields[idx]
	if f.kind != .string_t {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'field is not string_t')
	}
	if f.max_bytes > 0 && u64(v.len) > f.max_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string length exceeds field max_bytes')
	}
	if v != '' {
		view := unsafe { v.str.vbytes(v.len) }
		bytes.validate_utf8(view) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			return errors.new_literal(err_invalid_utf8, .invalid_input, 'invalid UTF-8 string')
		}
	}
	cloned := if v != '' { v.clone() } else { '' }
	if r.values[idx].is_set && r.values[idx].str_v.len > 0 {
		unsafe { r.values[idx].str_v.free() }
	}
	r.values[idx].is_set = true
	r.values[idx].str_v = cloned
}

// get_bool returns the value of a set bool_t field, or none.
pub fn (r &Record) get_bool(id u32) ?bool {
	if !r.initialized {
		return none
	}
	idx := find_field_meta_index(r.fields, id)
	if idx < 0 || !r.values[idx].is_set || r.fields[idx].kind != .bool_t {
		return none
	}
	return r.values[idx].bool_v
}

// get_i64 returns the value of a set signed integer field, or none.
pub fn (r &Record) get_i64(id u32) ?i64 {
	if !r.initialized {
		return none
	}
	idx := find_field_meta_index(r.fields, id)
	if idx < 0 || !r.values[idx].is_set || !is_signed_int_kind(r.fields[idx].kind) {
		return none
	}
	return r.values[idx].i64_v
}

// get_u64 returns the value of a set unsigned integer field, or none.
pub fn (r &Record) get_u64(id u32) ?u64 {
	if !r.initialized {
		return none
	}
	idx := find_field_meta_index(r.fields, id)
	if idx < 0 || !r.values[idx].is_set || !is_unsigned_int_kind(r.fields[idx].kind) {
		return none
	}
	return r.values[idx].u64_v
}

// get_f64 returns the value of a set float field, or none.
pub fn (r &Record) get_f64(id u32) ?f64 {
	if !r.initialized {
		return none
	}
	idx := find_field_meta_index(r.fields, id)
	if idx < 0 || !r.values[idx].is_set {
		return none
	}
	k := r.fields[idx].kind
	if k != .f32_t && k != .f64_t {
		return none
	}
	return r.values[idx].f64_v
}

// get_bytes_view returns a non-owning slice view of a set bytes_t field, or none.
pub fn (r &Record) get_bytes_view(id u32) ?[]u8 {
	if !r.initialized {
		return none
	}
	idx := find_field_meta_index(r.fields, id)
	if idx < 0 || !r.values[idx].is_set || r.fields[idx].kind != .bytes_t {
		return none
	}
	return r.values[idx].bytes_v
}

// get_string_view returns a non-owning string view of a set string_t field, or none.
pub fn (r &Record) get_string_view(id u32) ?string {
	if !r.initialized {
		return none
	}
	idx := find_field_meta_index(r.fields, id)
	if idx < 0 || !r.values[idx].is_set || r.fields[idx].kind != .string_t {
		return none
	}
	return r.values[idx].str_v
}

// unknown_count returns the number of preserved unknown fields.
pub fn (r &Record) unknown_count() int {
	if !r.initialized {
		return 0
	}
	return r.unknowns.len
}

// unknown_at returns a non-owning UnknownFieldView at index i.
pub fn (r &Record) unknown_at(i int) !UnknownFieldView {
	if !r.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized record')
	}
	if i < 0 || i >= r.unknowns.len {
		return errors.new_literal(err_unknown_field, .invalid_input, 'unknown field index out of bounds')
	}
	u := r.unknowns[i]
	return UnknownFieldView{
		source_format: u.source_format
		field_id:      u.field_id
		wire_type:     u.wire_type
		raw:           u.raw
	}
}

// destroy releases all owned memory in Record idempotently under -gc none.
pub fn (mut r Record) destroy() {
	if !r.initialized {
		return
	}
	r.initialized = false
	for i := 0; i < r.values.len; i++ {
		if r.values[i].is_set {
			if r.values[i].bytes_v.cap > 0 {
				unsafe { r.values[i].bytes_v.free() }
			}
			if r.values[i].str_v.len > 0 {
				unsafe { r.values[i].str_v.free() }
			}
		}
	}
	if r.values.cap > 0 {
		unsafe { r.values.free() }
	}
	if r.fields.cap > 0 {
		unsafe { r.fields.free() }
	}
	for i := 0; i < r.unknowns.len; i++ {
		if r.unknowns[i].raw.cap > 0 {
			unsafe { r.unknowns[i].raw.free() }
		}
	}
	if r.unknowns.cap > 0 {
		unsafe { r.unknowns.free() }
	}
	r = Record{}
}

// compile validates policies, limits, and schema constraints and produces a CompiledCodec.
pub fn compile(s &schema.Schema, format WireFormat, determinism DeterminismPolicy, unknown UnknownFieldPolicy, limits codec.Limits) !CompiledCodec {
	if !s.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized schema')
	}
	if format == .unset || determinism == .unset || unknown == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'codec policies must not be unset')
	}
	limits.validate() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return errors.new_literal(err_invalid_limits, .invalid_input, 'codec limits must have all fields > 0')
	}
	fp := s.fingerprint() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		return errors.new_literal(err_schema_invalid, .invalid_input, 'failed to fingerprint schema')
	}
	n := s.field_count()
	mut fields := []CompiledField{cap: n}
	for i := 0; i < n; i++ {
		fv := s.field_at(i) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			for j := 0; j < fields.len; j++ {
				if fields[j].name.len > 0 {
					unsafe { fields[j].name.free() }
				}
			}
			if fields.cap > 0 {
				unsafe { fields.free() }
			}
			return errors.new_literal(err_schema_invalid, .invalid_input, 'failed to read schema field')
		}
		if format == .protobuf_wire {
			if fv.id == 0 || fv.id > 536870911 || (fv.id >= 19000 && fv.id <= 19999) {
				for j := 0; j < fields.len; j++ {
					if fields[j].name.len > 0 {
						unsafe { fields[j].name.free() }
					}
				}
				if fields.cap > 0 {
					unsafe { fields.free() }
				}
				return errors.new_literal(err_schema_invalid, .invalid_input, 'field id invalid for protobuf wire format')
			}
		}
		fields << CompiledField{
			id:          fv.id
			name:        if fv.name.len > 0 { fv.name.clone() } else { '' }
			kind:        fv.kind
			requirement: fv.requirement
			default_val: fv.default_val
			max_bytes:   fv.max_bytes
		}
	}
	return CompiledCodec{
		format:      format
		determinism: determinism
		unknown:     unknown
		limits:      limits
		fingerprint: fp
		initialized: true
		fields:      fields
	}
}

// is_valid reports whether the CompiledCodec is initialized.
pub fn (c &CompiledCodec) is_valid() bool {
	return c.initialized
}

// schema_fingerprint returns the cached SHA-256 fingerprint of the compiled schema.
pub fn (c &CompiledCodec) schema_fingerprint() [32]u8 {
	return c.fingerprint
}

// destroy releases all owned memory in CompiledCodec idempotently under -gc none.
pub fn (mut c CompiledCodec) destroy() {
	if !c.initialized {
		return
	}
	c.initialized = false
	for i := 0; i < c.fields.len; i++ {
		if c.fields[i].name.len > 0 {
			unsafe { c.fields[i].name.free() }
		}
	}
	if c.fields.cap > 0 {
		unsafe { c.fields.free() }
	}
	c = CompiledCodec{}
}

fn validate_encode_preconditions(c &CompiledCodec, rec &Record) !int {
	if !c.initialized || !rec.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized codec or record')
	}
	if rec.fingerprint != c.fingerprint {
		return errors.new_literal(err_schema_invalid, .invalid_input, 'record schema fingerprint does not match codec')
	}
	mut elem_count := 0
	for i := 0; i < c.fields.len; i++ {
		cf := c.fields[i]
		rv := rec.values[i]
		if !rv.is_set {
			if cf.requirement == .required {
				return errors.new_literal(err_missing_required, .invalid_input, 'missing required field')
			}
			continue
		}
		elem_count++
		if cf.kind == .bytes_t {
			if u64(rv.bytes_v.len) > c.limits.max_frame_bytes {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'bytes field exceeds max_frame_bytes')
			}
			if cf.max_bytes > 0 && u64(rv.bytes_v.len) > cf.max_bytes {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'bytes field exceeds max_bytes')
			}
		} else if cf.kind == .string_t {
			if u64(rv.str_v.len) > c.limits.max_string_bytes {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string field exceeds max_string_bytes')
			}
			if cf.max_bytes > 0 && u64(rv.str_v.len) > cf.max_bytes {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'string field exceeds max_bytes')
			}
		}
	}
	for i := 0; i < rec.unknowns.len; i++ {
		if rec.unknowns[i].source_format != c.format {
			return errors.new_literal(err_incompatible_migration, .conflict, 'cannot re-emit unknown field into a different wire format')
		}
	}
	if rec.unknowns.len > 0 {
		if c.unknown == .reject {
			return errors.new_literal(err_unknown_field, .invalid_input, 'record contains unknown fields under reject policy')
		}
		if c.unknown == .preserve {
			elem_count += rec.unknowns.len
		}
	}
	if elem_count > c.limits.max_elements {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'record field count exceeds max_elements')
	}
	return elem_count
}

fn measure_record_encoded_size(c &CompiledCodec, rec &Record, elem_count int) !int {
	return match c.format {
		.protobuf_wire { measure_protobuf_record(c, rec) }
		.cbor_rfc8949 { measure_cbor_record(c, rec, elem_count) }
		.unset { errors.new_literal(err_invalid_policy, .invalid_input, 'unset wire format') }
	}
}

// encode_record_into encodes rec into dst atomically (dst is untouched on any error).
pub fn encode_record_into(c &CompiledCodec, rec &Record, mut dst []u8) !int {
	elem_count := validate_encode_preconditions(c, rec)!
	needed := measure_record_encoded_size(c, rec, elem_count)!
	if u64(needed) > c.limits.max_frame_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'encoded record exceeds max_frame_bytes')
	}
	if dst.len < needed {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for encoded record')
	}
	match c.format {
		.protobuf_wire {
			return write_protobuf_record(c, rec, mut dst)
		}
		.cbor_rfc8949 {
			return write_cbor_record(c, rec, elem_count, mut dst)
		}
		.unset {
			return errors.new_literal(err_invalid_policy, .invalid_input, 'unset wire format')
		}
	}
}

// encode_record allocates an exact-sized buffer and encodes rec into it.
pub fn encode_record(c &CompiledCodec, rec &Record) ![]u8 {
	elem_count := validate_encode_preconditions(c, rec)!
	needed := measure_record_encoded_size(c, rec, elem_count)!
	if u64(needed) > c.limits.max_frame_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'encoded record exceeds max_frame_bytes')
	}
	mut out := []u8{len: needed}
	encode_record_into(c, rec, mut out) or {
		unsafe { out.free() }
		return err
	}
	return out
}

fn destroy_record_parts(mut fields []FieldMeta, mut values []RecordValue, mut unknowns []OwnedUnknownField) {
	for i := 0; i < values.len; i++ {
		if values[i].is_set {
			if values[i].bytes_v.cap > 0 {
				unsafe { values[i].bytes_v.free() }
			}
			if values[i].str_v.len > 0 {
				unsafe { values[i].str_v.free() }
			}
		}
	}
	if values.cap > 0 {
		unsafe { values.free() }
	}
	if fields.cap > 0 {
		unsafe { fields.free() }
	}
	for i := 0; i < unknowns.len; i++ {
		if unknowns[i].raw.cap > 0 {
			unsafe { unknowns[i].raw.free() }
		}
	}
	if unknowns.cap > 0 {
		unsafe { unknowns.free() }
	}
}

fn push_unknown_field(mut unknowns []OwnedUnknownField, item OwnedUnknownField, max_elements int) ! {
	if unknowns.len >= max_elements {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'unknown field count exceeds max_elements')
	}
	if unknowns.len == unknowns.cap {
		mut new_cap := if unknowns.cap == 0 { 8 } else { unknowns.cap * 2 }
		if new_cap > max_elements {
			new_cap = max_elements
		}
		mut next := []OwnedUnknownField{cap: new_cap}
		for i := 0; i < unknowns.len; i++ {
			next << unknowns[i]
		}
		if unknowns.cap > 0 {
			unsafe { unknowns.free() }
		}
		unsafe {
			unknowns = next
		}
	}
	unknowns << item
}

// decode_record decodes src according to c's WireFormat and policies into an owned Record.
pub fn decode_record(c &CompiledCodec, src []u8) !Record {
	if !c.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized codec')
	}
	if u64(src.len) > c.limits.max_frame_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'input exceeds max_frame_bytes')
	}
	mut unk_cap := 0
	if c.unknown == .preserve && src.len >= 2 {
		half := src.len / 2
		lim_cap := if c.limits.max_elements < 64 { c.limits.max_elements } else { 64 }
		unk_cap = if half < lim_cap { half } else { lim_cap }
	}
	mut values := []RecordValue{len: c.fields.len}
	mut unknowns := if unk_cap > 0 {
		[]OwnedUnknownField{cap: unk_cap}
	} else {
		[]OwnedUnknownField{}
	}
	match c.format {
		.protobuf_wire {
			decode_protobuf_record(c, src, mut values, mut unknowns) or {
				mut no_fields := []FieldMeta{}
				destroy_record_parts(mut no_fields, mut values, mut unknowns)
				return err
			}
		}
		.cbor_rfc8949 {
			decode_cbor_record(c, src, mut values, mut unknowns) or {
				mut no_fields := []FieldMeta{}
				destroy_record_parts(mut no_fields, mut values, mut unknowns)
				return err
			}
		}
		.unset {
			mut no_fields := []FieldMeta{}
			destroy_record_parts(mut no_fields, mut values, mut unknowns)
			return errors.new_literal(err_invalid_policy, .invalid_input, 'unset wire format')
		}
	}
	mut set_count := 0
	for i := 0; i < c.fields.len; i++ {
		if values[i].is_set {
			set_count++
		} else if c.fields[i].requirement == .required {
			mut no_fields := []FieldMeta{}
			destroy_record_parts(mut no_fields, mut values, mut unknowns)
			return errors.new_literal(err_missing_required, .invalid_input, 'missing required field')
		}
	}
	if set_count + unknowns.len > c.limits.max_elements {
		mut no_fields := []FieldMeta{}
		destroy_record_parts(mut no_fields, mut values, mut unknowns)
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'decoded field count exceeds max_elements')
	}
	mut fields := []FieldMeta{cap: c.fields.len}
	for i := 0; i < c.fields.len; i++ {
		cf := c.fields[i]
		fields << FieldMeta{
			id:          cf.id
			kind:        cf.kind
			requirement: cf.requirement
			default_val: cf.default_val
			max_bytes:   cf.max_bytes
		}
	}
	return Record{
		initialized: true
		fingerprint: c.fingerprint
		fields:      fields
		values:      values
		unknowns:    unknowns
	}
}

// encode_struct encodes a V struct matching c's compiled schema by field name and kind.
pub fn encode_struct[T](c &CompiledCodec, val T) ![]u8 {
	if !c.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized codec')
	}
	mut count := 0
	$for _ in T.fields {
		count++
	}
	if count != c.fields.len {
		return errors.new_literal(err_schema_invalid, .invalid_input, 'struct field count does not match compiled schema')
	}
	$for f in T.fields {
		idx := find_compiled_field_by_name(c.fields, f.name)
		if idx < 0 {
			return errors.new_literal(err_schema_invalid, .invalid_input, 'struct field missing from compiled schema')
		}
		mut kind := schema.FieldKind.unset
		$if f.typ is bool {
			kind = .bool_t
		} $else $if f.typ is i8 {
			kind = .i8_t
		} $else $if f.typ is i16 {
			kind = .i16_t
		} $else $if f.typ is i32 {
			kind = .i32_t
		} $else $if f.typ is int {
			kind = .i32_t
		} $else $if f.typ is i64 {
			kind = .i64_t
		} $else $if f.typ is u8 {
			kind = .u8_t
		} $else $if f.typ is u16 {
			kind = .u16_t
		} $else $if f.typ is u32 {
			kind = .u32_t
		} $else $if f.typ is u64 {
			kind = .u64_t
		} $else $if f.typ is f32 {
			kind = .f32_t
		} $else $if f.typ is f64 {
			kind = .f64_t
		} $else $if f.typ is []u8 {
			kind = .bytes_t
		} $else $if f.typ is string {
			kind = .string_t
		} $else {
			return errors.new_literal(err_schema_invalid, .invalid_input, 'unsupported struct field type')
		}
		if kind != c.fields[idx].kind {
			return errors.new_literal(err_type_mismatch, .invalid_input, 'struct field kind does not match compiled schema')
		}
	}
	mut rec := unsafe { &Record(vcalloc(int(sizeof(Record)))) }
	if rec == unsafe { nil } {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'unable to allocate record')
	}
	unsafe {
		*rec = new_record_from_compiled(c, 0)
	}
	defer {
		rec.destroy()
		unsafe { free(rec) }
	}
	$for f in T.fields {
		idx := find_compiled_field_by_name(c.fields, f.name)
		fid := c.fields[idx].id
		$if f.typ is bool {
			rec.set_bool(fid, val.$(f.name))!
		} $else $if f.typ is i8 {
			rec.set_i64(fid, i64(val.$(f.name)))!
		} $else $if f.typ is i16 {
			rec.set_i64(fid, i64(val.$(f.name)))!
		} $else $if f.typ is i32 {
			rec.set_i64(fid, i64(val.$(f.name)))!
		} $else $if f.typ is int {
			rec.set_i64(fid, i64(val.$(f.name)))!
		} $else $if f.typ is i64 {
			rec.set_i64(fid, val.$(f.name))!
		} $else $if f.typ is u8 {
			rec.set_u64(fid, u64(val.$(f.name)))!
		} $else $if f.typ is u16 {
			rec.set_u64(fid, u64(val.$(f.name)))!
		} $else $if f.typ is u32 {
			rec.set_u64(fid, u64(val.$(f.name)))!
		} $else $if f.typ is u64 {
			rec.set_u64(fid, val.$(f.name))!
		} $else $if f.typ is f32 {
			rec.set_f64(fid, f64(val.$(f.name)))!
		} $else $if f.typ is f64 {
			rec.set_f64(fid, val.$(f.name))!
		} $else $if f.typ is []u8 {
			rec.set_bytes(fid, val.$(f.name))!
		} $else $if f.typ is string {
			rec.set_string(fid, val.$(f.name))!
		}
	}
	return encode_record(c, rec)
}

// decode_struct decodes src into a V struct matching c's compiled schema.
// Under -gc none, caller owns any decoded string/[]u8 fields.
pub fn decode_struct[T](c &CompiledCodec, src []u8) !T {
	if !c.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized codec')
	}
	mut count := 0
	$for _ in T.fields {
		count++
	}
	if count != c.fields.len {
		return errors.new_literal(err_schema_invalid, .invalid_input, 'struct field count does not match compiled schema')
	}
	$for f in T.fields {
		idx := find_compiled_field_by_name(c.fields, f.name)
		if idx < 0 {
			return errors.new_literal(err_schema_invalid, .invalid_input, 'struct field missing from compiled schema')
		}
		mut kind := schema.FieldKind.unset
		$if f.typ is bool {
			kind = .bool_t
		} $else $if f.typ is i8 {
			kind = .i8_t
		} $else $if f.typ is i16 {
			kind = .i16_t
		} $else $if f.typ is i32 {
			kind = .i32_t
		} $else $if f.typ is int {
			kind = .i32_t
		} $else $if f.typ is i64 {
			kind = .i64_t
		} $else $if f.typ is u8 {
			kind = .u8_t
		} $else $if f.typ is u16 {
			kind = .u16_t
		} $else $if f.typ is u32 {
			kind = .u32_t
		} $else $if f.typ is u64 {
			kind = .u64_t
		} $else $if f.typ is f32 {
			kind = .f32_t
		} $else $if f.typ is f64 {
			kind = .f64_t
		} $else $if f.typ is []u8 {
			kind = .bytes_t
		} $else $if f.typ is string {
			kind = .string_t
		} $else {
			return errors.new_literal(err_schema_invalid, .invalid_input, 'unsupported struct field type')
		}
		if kind != c.fields[idx].kind {
			return errors.new_literal(err_type_mismatch, .invalid_input, 'struct field kind does not match compiled schema')
		}
	}
	mut rec := unsafe { &Record(vcalloc(int(sizeof(Record)))) }
	if rec == unsafe { nil } {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'unable to allocate record')
	}
	unsafe {
		*rec = decode_record(c, src) or {
			free(rec)
			return err
		}
	}
	mut out := T{}
	$for f in T.fields {
		idx := find_compiled_field_by_name(c.fields, f.name)
		if rec.values[idx].is_set {
			$if f.typ is bool {
				out.$(f.name) = rec.values[idx].bool_v
			} $else $if f.typ is i8 {
				out.$(f.name) = i8(rec.values[idx].i64_v)
			} $else $if f.typ is i16 {
				out.$(f.name) = i16(rec.values[idx].i64_v)
			} $else $if f.typ is i32 {
				out.$(f.name) = i32(rec.values[idx].i64_v)
			} $else $if f.typ is int {
				out.$(f.name) = int(rec.values[idx].i64_v)
			} $else $if f.typ is i64 {
				out.$(f.name) = rec.values[idx].i64_v
			} $else $if f.typ is u8 {
				out.$(f.name) = u8(rec.values[idx].u64_v)
			} $else $if f.typ is u16 {
				out.$(f.name) = u16(rec.values[idx].u64_v)
			} $else $if f.typ is u32 {
				out.$(f.name) = u32(rec.values[idx].u64_v)
			} $else $if f.typ is u64 {
				out.$(f.name) = rec.values[idx].u64_v
			} $else $if f.typ is f32 {
				out.$(f.name) = f32(rec.values[idx].f64_v)
			} $else $if f.typ is f64 {
				out.$(f.name) = rec.values[idx].f64_v
			} $else $if f.typ is []u8 {
				bv := rec.values[idx].bytes_v
				out.$(f.name) = if bv.len > 0 { bv.clone() } else { []u8{} }
			} $else $if f.typ is string {
				sv := rec.values[idx].str_v
				out.$(f.name) = if sv != '' { sv.clone() } else { '' }
			}
		}
	}
	rec.destroy()
	unsafe { free(rec) }
	return out
}
