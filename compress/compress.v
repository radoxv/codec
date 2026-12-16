// Module compress provides bounded, streaming, standard-interoperable compression
// and decompression (DEFLATE, zlib, gzip, LZ4 Frame, Snappy Frame) with hard
// anti-decompression-bomb limits, base.resources.Budget accounting, and verified
// LZ4 prefix dictionaries.
module compress

import base.errors
import base.resources
import memory

pub const err_invalid_policy = 30501
pub const err_invalid_limits = 30502
pub const err_uninitialized = 30503
pub const err_input_too_large = 30504
pub const err_output_too_large = 30505
pub const err_ratio_exceeded = 30506
pub const err_memory_limit_exceeded = 30507
pub const err_corrupt_stream = 30508
pub const err_corrupt_checksum = 30509
pub const err_unexpected_eof = 30510
pub const err_buffer_too_small = 30511
pub const err_invalid_dictionary = 30512
pub const err_dictionary_mismatch = 30513
pub const err_stream_finished = 30514
pub const err_unsupported = 30515

// Algorithm selects a standard wire compression format.
// Zero value .unset fails closed with err_invalid_policy.
pub enum Algorithm {
	unset
	deflate
	zlib
	gzip
	lz4_frame
	snappy_frame
}

// Level selects compression effort.
// Zero value .unset fails closed with err_invalid_policy.
pub enum Level {
	unset
	store
	fast
	balanced
}

// DecoderState reports the current state of a streaming Decoder.
pub enum DecoderState {
	unset
	need_input
	has_output
	finished
	failed
}

// OwnedBytes is a single-owner heap byte buffer.
// When created by decode_with_budget, it retains its base.resources.Lease
// until destroy() is called.
pub struct OwnedBytes {
mut:
	data         []u8
	has_lease    bool
	lease        resources.Lease
	leased_bytes u64
}

// bytes returns a non-owning view of the owned bytes (empty if destroyed).
pub fn (o &OwnedBytes) bytes() []u8 {
	return o.data
}

// len returns the byte length of the owned buffer.
pub fn (o &OwnedBytes) len() int {
	return o.data.len
}

// budget_bytes returns the live leased bytes still charged to a Budget (0 if unbudgeted or destroyed).
pub fn (o &OwnedBytes) budget_bytes() u64 {
	if !o.has_lease {
		return 0
	}
	return o.leased_bytes
}

// destroy zeroes and frees the owned buffer and releases any retained Lease; strictly idempotent.
pub fn (mut o OwnedBytes) destroy() {
	if o.data.len > 0 || o.data.cap > 0 {
		memory.zeroize_bytes(mut o.data)
		unsafe { o.data.free() }
		o.data = []u8{}
	}
	if o.has_lease {
		o.has_lease = false
		o.leased_bytes = 0
		o.lease.close()
	}
}

fn validate_algo(algo Algorithm) ! {
	if algo == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'compression algorithm must not be unset')
	}
}

fn validate_level(level Level) ! {
	if level == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'compression level must not be unset')
	}
}

fn encode_raw_dispatch(data []u8, algo Algorithm, level Level) ![]u8 {
	return match algo {
		.deflate { deflate_raw(data, level)! }
		.zlib { deflate_zlib(data, level)! }
		.gzip { deflate_gzip(data, level)! }
		.lz4_frame { lz4_encode_frame(data, level, unsafe { nil })! }
		.snappy_frame { snappy_encode_frame(data, level)! }
		.unset {
			errors.new_literal(err_invalid_policy, .invalid_input, 'compression algorithm must not be unset')
		}
	}
}

struct BudgetTracker {
	has_budget       bool
	max_memory_bytes u64
mut:
	budget        &resources.Budget = unsafe { nil }
	has_out_lease bool
	out_lease     resources.Lease
	charged       u64
}

fn (mut bt BudgetTracker) reserve(cap_needed u64) ! {
	if cap_needed > bt.max_memory_bytes {
		return errors.new_literal(err_memory_limit_exceeded, .limit_exceeded, 'peak memory exceeds max_memory_bytes')
	}
	if !bt.has_budget {
		return
	}
	if cap_needed <= bt.charged {
		return
	}
	if rem := bt.budget.remaining() {
		if cap_needed - bt.charged > rem {
			return errors.new_literal(err_memory_limit_exceeded, .limit_exceeded, 'compression memory budget exceeded')
		}
	}
	if bt.has_out_lease {
		bt.out_lease.close()
		bt.has_out_lease = false
		bt.charged = 0
	}
	bt.out_lease = bt.budget.acquire(cap_needed) or { return map_budget_error(err) }
	bt.has_out_lease = true
	bt.charged = cap_needed
}

fn (mut bt BudgetTracker) rollback() {
	if bt.has_out_lease {
		bt.out_lease.close()
		bt.has_out_lease = false
		bt.charged = 0
	}
}

fn (mut bt BudgetTracker) take_lease() (bool, resources.Lease, u64) {
	if !bt.has_out_lease {
		return false, resources.Lease{}, 0
	}
	l := bt.out_lease
	c := bt.charged
	bt.has_out_lease = false
	bt.out_lease = resources.Lease{}
	bt.charged = 0
	return true, l, c
}

fn decode_raw_dispatch_budgeted(data []u8, algo Algorithm, limits Limits, mut bt BudgetTracker) ![]u8 {
	return match algo {
		.deflate { inflate_deflate(data, limits, mut bt)! }
		.zlib { inflate_zlib(data, limits, mut bt)! }
		.gzip { inflate_gzip(data, limits, mut bt)! }
		.lz4_frame { lz4_decode_frame(data, limits, unsafe { nil }, mut bt)! }
		.snappy_frame { snappy_decode_frame(data, limits, mut bt)! }
		.unset {
			errors.new_literal(err_invalid_policy, .invalid_input, 'compression algorithm must not be unset')
		}
	}
}

fn decode_raw_dispatch(data []u8, algo Algorithm, limits Limits) ![]u8 {
	mut bt := BudgetTracker{
		has_budget:       false
		max_memory_bytes: limits.max_memory_bytes
	}
	return decode_raw_dispatch_budgeted(data, algo, limits, mut bt)!
}

// encode compresses data using algo and level within limits.
pub fn encode(data []u8, algo Algorithm, level Level, limits Limits) !OwnedBytes {
	validate_algo(algo)!
	validate_level(level)!
	limits.validate()!
	if u64(data.len) > limits.max_input_bytes {
		return errors.new_literal(err_input_too_large, .limit_exceeded, 'input exceeds max_input_bytes')
	}
	mut out := encode_raw_dispatch(data, algo, level)!
	if u64(out.len) > limits.max_output_bytes {
		unsafe { out.free() }
		return errors.new_literal(err_output_too_large, .limit_exceeded, 'compressed output exceeds max_output_bytes')
	}
	return OwnedBytes{
		data: out
	}
}

// encode_into compresses data into caller-provided dst.
// Error-atomic: dst is untouched on error.
pub fn encode_into(mut dst []u8, data []u8, algo Algorithm, level Level, limits Limits) !int {
	mut ob := encode(data, algo, level, limits)!
	defer {
		ob.destroy()
	}
	if ob.len() > dst.len {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small')
	}
	if ob.len() > 0 {
		unsafe {
			vmemcpy(dst.data, ob.data.data, ob.len())
		}
	}
	return ob.len()
}

// decode decompresses data using algo within anti-decompression-bomb limits.
pub fn decode(data []u8, algo Algorithm, limits Limits) !OwnedBytes {
	validate_algo(algo)!
	limits.validate()!
	if u64(data.len) > limits.max_input_bytes {
		return errors.new_literal(err_input_too_large, .limit_exceeded, 'compressed input exceeds max_input_bytes')
	}
	out := decode_raw_dispatch(data, algo, limits)!
	return OwnedBytes{
		data: out
	}
}

// decode_into decompresses data into caller-provided dst after validating the full stream and checksum.
pub fn decode_into(mut dst []u8, data []u8, algo Algorithm, limits Limits) !int {
	mut ob := decode(data, algo, limits)!
	defer {
		ob.destroy()
	}
	if ob.len() > dst.len {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small')
	}
	if ob.len() > 0 {
		unsafe {
			vmemcpy(dst.data, ob.data.data, ob.len())
		}
	}
	return ob.len()
}

fn map_budget_error(err IError) IError {
	code := err.code()
	errors.destroy_error(err)
	if code == resources.err_uninitialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized budget')
	}
	return errors.new_literal(err_memory_limit_exceeded, .limit_exceeded, 'compression memory budget exceeded')
}

// decode_with_budget decompresses data while accounting live output capacity
// against budget prior to allocation/growth. The output lease remains held in OwnedBytes
// until OwnedBytes.destroy() is called.
pub fn decode_with_budget(data []u8, algo Algorithm, limits Limits, mut budget resources.Budget) !OwnedBytes {
	validate_algo(algo)!
	limits.validate()!
	if u64(data.len) > limits.max_input_bytes {
		return errors.new_literal(err_input_too_large, .limit_exceeded, 'compressed input exceeds max_input_bytes')
	}
	mut bt := BudgetTracker{
		has_budget:       true
		max_memory_bytes: limits.max_memory_bytes
		budget:           unsafe { &budget }
	}
	mut ok := false
	defer {
		if !ok {
			bt.rollback()
		}
	}

	mut out := decode_raw_dispatch_budgeted(data, algo, limits, mut bt)!
	if out.len == 0 {
		unsafe { out.free() }
		bt.rollback()
		ok = true
		return OwnedBytes{
			data: []u8{}
		}
	}
	has_lease, output_lease, leased_bytes := bt.take_lease()
	ok = true
	return OwnedBytes{
		data:         out
		has_lease:    has_lease
		lease:        output_lease
		leased_bytes: leased_bytes
	}
}

// Compressor provides bounded streaming compression.
// Single-owner; call destroy() when done (or after finish()).
pub struct Compressor {
	algo   Algorithm
	level  Level
	limits Limits
mut:
	buf      []u8
	finished bool
	valid    bool
}

// new_compressor constructs a streaming Compressor for algo and level within limits.
pub fn new_compressor(algo Algorithm, level Level, limits Limits) !Compressor {
	validate_algo(algo)!
	validate_level(level)!
	limits.validate()!
	return Compressor{
		algo:   algo
		level:  level
		limits: limits
		buf:    []u8{cap: 64}
		valid:  true
	}
}

// write appends uncompressed bytes to the compressor buffer, bounded by limits.max_input_bytes.
pub fn (mut c Compressor) write(chunk []u8) !int {
	if !c.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized compressor')
	}
	if c.finished {
		return errors.new_literal(err_stream_finished, .closed, 'compressor already finished')
	}
	if u64(chunk.len) > c.limits.max_input_bytes - u64(c.buf.len) {
		return errors.new_literal(err_input_too_large, .limit_exceeded, 'input exceeds max_input_bytes')
	}
	append_slice(mut c.buf, chunk)!
	return chunk.len
}

// finish finalizes the compressed stream and returns OwnedBytes.
pub fn (mut c Compressor) finish() !OwnedBytes {
	if !c.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized compressor')
	}
	if c.finished {
		return errors.new_literal(err_stream_finished, .closed, 'compressor already finished')
	}
	c.finished = true
	mut out := encode_raw_dispatch(c.buf, c.algo, c.level)!
	if u64(out.len) > c.limits.max_output_bytes {
		unsafe { out.free() }
		return errors.new_literal(err_output_too_large, .limit_exceeded, 'compressed output exceeds max_output_bytes')
	}
	return OwnedBytes{
		data: out
	}
}

// destroy zeroes and frees internal compressor buffers; strictly idempotent.
pub fn (mut c Compressor) destroy() {
	if !c.valid && c.buf.cap == 0 {
		return
	}
	c.valid = false
	c.finished = true
	memory.zeroize_bytes(mut c.buf)
	unsafe { c.buf.free() }
	c.buf = []u8{}
}

// Decoder provides bounded streaming decompression with incremental limit checks
// and explicit EOF/checksum verification on finish().
// Single-owner; call destroy() when done.
pub struct Decoder {
	algo   Algorithm
	limits Limits
mut:
	st              DecoderState
	in_buf          []u8
	in_pos          int
	out_buf         []u8
	out_pos         int
	total_in        u64
	consumed_in     u64
	total_out       u64
	snappy_hdr_seen bool
	valid           bool
}

// new_decoder constructs a streaming Decoder for algo within limits.
pub fn new_decoder(algo Algorithm, limits Limits) !Decoder {
	validate_algo(algo)!
	limits.validate()!
	return Decoder{
		algo:    algo
		limits:  limits
		st:      .need_input
		in_buf:  []u8{cap: 64}
		out_buf: []u8{cap: 64}
		valid:   true
	}
}

fn (mut d Decoder) compact_in_buf() {
	if d.in_pos <= 0 {
		return
	}
	rem := d.in_buf.len - d.in_pos
	if rem > 0 {
		unsafe {
			vmemmove(d.in_buf.data, &u8(d.in_buf.data) + d.in_pos, rem)
		}
	}
	unsafe {
		d.in_buf.len = rem
	}
	d.in_pos = 0
}

fn (mut d Decoder) compact_out_buf() {
	if d.out_pos <= 0 {
		return
	}
	rem := d.out_buf.len - d.out_pos
	if rem > 0 {
		unsafe {
			vmemmove(d.out_buf.data, &u8(d.out_buf.data) + d.out_pos, rem)
		}
	}
	unsafe {
		d.out_buf.len = rem
	}
	d.out_pos = 0
}

fn (mut d Decoder) feed_snappy() ! {
	if !d.snappy_hdr_seen {
		if d.in_buf.len - d.in_pos < 10 {
			return
		}
		for i := 0; i < 10; i++ {
			if d.in_buf[d.in_pos + i] != snappy_stream_id[i] {
				d.st = .failed
				return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid snappy stream identifier')
			}
		}
		d.in_pos += 10
		d.consumed_in += 10
		d.snappy_hdr_seen = true
	}
	mut bt := BudgetTracker{
		has_budget:       false
		max_memory_bytes: d.limits.max_memory_bytes
	}
	for d.in_buf.len - d.in_pos >= 4 {
		ctype := d.in_buf[d.in_pos]
		clen := int(u32(d.in_buf[d.in_pos + 1]) | (u32(d.in_buf[d.in_pos + 2]) << 8) | (u32(d.in_buf[d.in_pos + 3]) << 16))
		if d.in_buf.len - d.in_pos < 4 + clen {
			break
		}
		d.compact_out_buf()
		payload_start := d.in_pos + 4
		before_out := d.out_buf.len
		base_out_offset := d.total_out - u64(before_out)
		snappy_decode_chunk(ctype, d.in_buf[payload_start..payload_start + clen], d.consumed_in + 4,
			base_out_offset, d.limits, mut d.out_buf, mut bt) or {
			d.st = .failed
			return err
		}
		produced := d.out_buf.len - before_out
		if produced > 0 {
			d.total_out += u64(produced)
			d.st = .has_output
		}
		d.in_pos += 4 + clen
		d.consumed_in += u64(4 + clen)
	}
	d.compact_in_buf()
}

// feed supplies compressed input bytes to the decoder.
pub fn (mut d Decoder) feed(chunk []u8) !int {
	if !d.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized decoder')
	}
	if d.st == .finished || d.st == .failed {
		return errors.new_literal(err_stream_finished, .closed, 'decoder stream already finished or failed')
	}
	if u64(chunk.len) > d.limits.max_input_bytes - d.total_in {
		d.st = .failed
		return errors.new_literal(err_input_too_large, .limit_exceeded, 'compressed input exceeds max_input_bytes')
	}
	append_slice(mut d.in_buf, chunk)!
	d.total_in += u64(chunk.len)
	if d.algo == .snappy_frame {
		d.feed_snappy()!
	}
	return chunk.len
}

// read drains available decompressed bytes into out.
// Returns 0 when no buffered output is available (check state() for .need_input vs .finished).
pub fn (mut d Decoder) read(mut out []u8) !int {
	if !d.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized decoder')
	}
	if d.st == .failed {
		return errors.new_literal(err_stream_finished, .closed, 'decoder is in failed state')
	}
	avail := d.out_buf.len - d.out_pos
	if avail <= 0 {
		return 0
	}
	n := if out.len < avail { out.len } else { avail }
	if n > 0 {
		unsafe {
			vmemcpy(out.data, &u8(d.out_buf.data) + d.out_pos, n)
		}
		d.out_pos += n
	}
	if d.out_pos >= d.out_buf.len {
		d.out_pos = 0
		unsafe {
			d.out_buf.len = 0
		}
		if d.st != .finished {
			d.st = .need_input
		}
	}
	return n
}

// finish signals EOF on the input stream, verifies clean end-of-stream and terminal checksums,
// and transitions the decoder to .finished (or .failed on truncation/corruption).
pub fn (mut d Decoder) finish() ! {
	if !d.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized decoder')
	}
	if d.st == .finished || d.st == .failed {
		return errors.new_literal(err_stream_finished, .closed, 'decoder stream already finished or failed')
	}
	if d.algo == .snappy_frame {
		if !d.snappy_hdr_seen || d.in_buf.len > d.in_pos {
			d.st = .failed
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated snappy stream')
		}
		d.st = .finished
		return
	}
	mut final_out := decode_raw_dispatch(d.in_buf, d.algo, d.limits) or {
		d.st = .failed
		return err
	}
	out_n := final_out.len
	if out_n > 0 {
		if d.out_buf.len == 0 {
			if d.out_buf.cap > 0 {
				unsafe { d.out_buf.free() }
			}
			d.out_buf = final_out
			d.out_pos = 0
		} else {
			defer {
				unsafe { final_out.free() }
			}
			append_slice(mut d.out_buf, final_out)!
		}
		d.total_out += u64(out_n)
	} else {
		unsafe { final_out.free() }
	}
	d.st = .finished
}

// state returns the current DecoderState.
pub fn (d &Decoder) state() DecoderState {
	if !d.valid {
		return .unset
	}
	return d.st
}

// is_finished reports whether the decoder has cleanly reached .finished.
pub fn (d &Decoder) is_finished() bool {
	return d.valid && d.st == .finished
}

// bytes_in returns total compressed bytes fed to the decoder.
pub fn (d &Decoder) bytes_in() u64 {
	return d.total_in
}

// bytes_out returns total decompressed bytes produced by the decoder.
pub fn (d &Decoder) bytes_out() u64 {
	return d.total_out
}

// destroy zeroes and frees internal decoder buffers; strictly idempotent.
pub fn (mut d Decoder) destroy() {
	if !d.valid && d.in_buf.cap == 0 && d.out_buf.cap == 0 {
		return
	}
	d.valid = false
	d.st = .unset
	memory.zeroize_bytes(mut d.in_buf)
	unsafe { d.in_buf.free() }
	d.in_buf = []u8{}
	memory.zeroize_bytes(mut d.out_buf)
	unsafe { d.out_buf.free() }
	d.out_buf = []u8{}
}
