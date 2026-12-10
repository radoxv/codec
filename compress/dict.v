module compress

import base.errors
import kernels.bits
import kernels.bytes
import memory

const dict_magic = [u8(`C`), `D`, `C`, `D`]!

struct DictGram {
mut:
	key_len    int
	sample_idx int
	offset     int
	count      u32
	hash       u64
	used       bool
}

// Dictionary holds a verified LZ4 prefix dictionary and its 32-bit xxHash32 ID.
// Single-owner heap container; immutable after construction (safe for concurrent
// read-only decode_with_dictionary calls while alive). Call destroy() once done.
pub struct Dictionary {
mut:
	dict_id u32
	payload []u8
	valid   bool
}

// id returns the canonical 32-bit xxHash32 identifier of the dictionary payload.
pub fn (d &Dictionary) id() u32 {
	if !d.valid {
		return 0
	}
	return d.dict_id
}

// len returns the dictionary payload length in bytes.
pub fn (d &Dictionary) len() int {
	if !d.valid {
		return 0
	}
	return d.payload.len
}

// bytes returns a non-owning view of the dictionary payload (empty if destroyed).
pub fn (d &Dictionary) bytes() []u8 {
	if !d.valid {
		return []u8{}
	}
	return d.payload
}

// destroy zeroes and frees the dictionary payload; strictly idempotent.
pub fn (mut d Dictionary) destroy() {
	if !d.valid && d.payload.cap == 0 {
		return
	}
	d.valid = false
	d.dict_id = 0
	memory.zeroize_bytes(mut d.payload)
	unsafe { d.payload.free() }
	d.payload = []u8{}
}

// serialize encodes d into the versioned 20-byte CDCD envelope with CRC32C.
pub fn (d &Dictionary) serialize() !OwnedBytes {
	if !d.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized dictionary')
	}
	total := 20 + d.payload.len
	mut out := []u8{cap: total}
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	for b in dict_magic {
		append_byte(mut out, b)!
	}
	append_byte(mut out, 1)! // version
	append_byte(mut out, 0)! // reserved
	append_byte(mut out, 0)! // reserved
	append_byte(mut out, 0)! // reserved
	write_u32_le(mut out, d.dict_id)!
	write_u32_le(mut out, u32(d.payload.len))!
	append_slice(mut out, d.payload)!
	crc := bits.crc32c(out)
	write_u32_le(mut out, crc)!
	ok = true
	return OwnedBytes{
		data: out
	}
}

fn fnv1a_64(data []u8) u64 {
	mut h := u64(14695981039346656037)
	for b in data {
		h ^= u64(b)
		h *= u64(1099511628211)
	}
	return h
}

// train_dictionary builds a deterministic prefix Dictionary from sample payloads.
pub fn train_dictionary(samples [][]u8, max_bytes int, limits Limits) !Dictionary {
	limits.validate()!
	if max_bytes <= 0 {
		return errors.new_literal(err_invalid_dictionary, .invalid_input, 'max_bytes must be positive')
	}
	if samples.len == 0 {
		return errors.new_literal(err_invalid_dictionary, .invalid_input, 'dictionary training requires non-empty samples')
	}
	mut total_in := u64(0)
	mut non_empty := 0
	for s in samples {
		if u64(s.len) > limits.max_input_bytes - total_in {
			return errors.new_literal(err_input_too_large, .limit_exceeded, 'training corpus exceeds max_input_bytes')
		}
		total_in += u64(s.len)
		if s.len > 0 {
			non_empty++
		}
	}
	if non_empty == 0 || total_in == 0 {
		return errors.new_literal(err_invalid_dictionary, .invalid_input, 'all dictionary training samples are empty')
	}
	mut cap := max_bytes
	if u64(cap) > limits.max_dictionary_bytes {
		cap = int(limits.max_dictionary_bytes)
	}
	if cap > 65536 {
		cap = 65536
	}

	mut table := []DictGram{len: 4096}
	defer {
		unsafe { table.free() }
	}
	for si, s in samples {
		gram_len := if s.len >= 8 {
			8
		} else if s.len >= 4 {
			4
		} else {
			0
		}
		if gram_len == 0 {
			continue
		}
		limit := s.len - gram_len
		for off := 0; off <= limit; off++ {
			g := s[off..off + gram_len]
			h := fnv1a_64(g)
			mut slot := int(h & u64(4095))
			for probe := 0; probe < 16; probe++ {
				if !table[slot].used {
					table[slot] = DictGram{
						key_len:    gram_len
						sample_idx: si
						offset:     off
						count:      1
						hash:       h
						used:       true
					}
					break
				}
				if table[slot].hash == h && table[slot].key_len == gram_len {
					prev_s := samples[table[slot].sample_idx]
					prev_g := prev_s[table[slot].offset..table[slot].offset + gram_len]
					if bytes.equal_bytes(prev_g, g) {
						table[slot].count++
						break
					}
				}
				slot = (slot + 1) & 4095
			}
		}
	}

	mut payload := []u8{cap: cap}
	mut ok := false
	defer {
		if !ok {
			unsafe { payload.free() }
		}
	}

	// Greedily pick highest-frequency n-grams deterministically.
	for payload.len < cap {
		mut best_idx := -1
		mut best_cnt := u32(0)
		for i := 0; i < table.len; i++ {
			if table[i].used && table[i].count > best_cnt {
				best_cnt = table[i].count
				best_idx = i
			}
		}
		if best_idx < 0 {
			break
		}
		g := table[best_idx]
		table[best_idx].used = false
		src := samples[g.sample_idx][g.offset..g.offset + g.key_len]
		rem := cap - payload.len
		take := if src.len <= rem { src.len } else { rem }
		append_slice(mut payload, src[0..take])!
	}

	// Fill any remaining capacity from samples if n-grams were sparse.
	if payload.len < cap {
		for s in samples {
			if payload.len >= cap {
				break
			}
			rem := cap - payload.len
			take := if s.len <= rem { s.len } else { rem }
			if take > 0 {
				append_slice(mut payload, s[0..take])!
			}
		}
	}

	did := xxh32(payload, 0)
	ok = true
	return Dictionary{
		dict_id: did
		payload: payload
		valid:   true
	}
}

// parse_dictionary validates and loads a Dictionary from a 20-byte CDCD envelope.
pub fn parse_dictionary(raw []u8, limits Limits) !Dictionary {
	limits.validate()!
	if u64(raw.len) > limits.max_input_bytes {
		return errors.new_literal(err_input_too_large, .limit_exceeded, 'dictionary input exceeds max_input_bytes')
	}
	if raw.len < 20 {
		return errors.new_literal(err_invalid_dictionary, .invalid_input, 'dictionary envelope too short')
	}
	for i := 0; i < 4; i++ {
		if raw[i] != dict_magic[i] {
			return errors.new_literal(err_invalid_dictionary, .invalid_input, 'invalid dictionary magic')
		}
	}
	if raw[4] != 1 || raw[5] != 0 || raw[6] != 0 || raw[7] != 0 {
		return errors.new_literal(err_invalid_dictionary, .invalid_input, 'invalid dictionary version or reserved bytes')
	}
	dict_id := read_u32_le(raw, 8)
	plen := read_u32_le(raw, 12)
	if plen == 0 || u64(plen) > limits.max_dictionary_bytes || plen > 65536 {
		return errors.new_literal(err_invalid_dictionary, .invalid_input, 'dictionary length out of bounds')
	}
	if raw.len != 20 + int(plen) {
		return errors.new_literal(err_invalid_dictionary, .invalid_input, 'dictionary envelope length mismatch')
	}
	body_end := 16 + int(plen)
	expected_crc := read_u32_le(raw, body_end)
	actual_crc := bits.crc32c(raw[0..body_end])
	if actual_crc != expected_crc {
		return errors.new_literal(err_corrupt_checksum, .corrupt, 'dictionary crc32c mismatch')
	}
	mut payload := []u8{len: int(plen)}
	unsafe {
		vmemcpy(payload.data, &u8(raw.data) + 16, int(plen))
	}
	if xxh32(payload, 0) != dict_id {
		unsafe { payload.free() }
		return errors.new_literal(err_invalid_dictionary, .invalid_input, 'dictionary id mismatch')
	}
	return Dictionary{
		dict_id: dict_id
		payload: payload
		valid:   true
	}
}

// encode_with_dictionary compresses data as an LZ4 Frame referencing dict.
pub fn encode_with_dictionary(data []u8, dict &Dictionary, level Level, limits Limits) !OwnedBytes {
	if dict == unsafe { nil } || !dict.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized dictionary')
	}
	if level == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'compression level must not be unset')
	}
	limits.validate()!
	if u64(data.len) > limits.max_input_bytes {
		return errors.new_literal(err_input_too_large, .limit_exceeded, 'input exceeds max_input_bytes')
	}
	mut out := lz4_encode_frame(data, level, dict)!
	if u64(out.len) > limits.max_output_bytes {
		unsafe { out.free() }
		return errors.new_literal(err_output_too_large, .limit_exceeded, 'compressed output exceeds max_output_bytes')
	}
	return OwnedBytes{
		data: out
	}
}

// decode_with_dictionary decompresses an LZ4 Frame using dict, verifying DictID.
pub fn decode_with_dictionary(data []u8, dict &Dictionary, limits Limits) !OwnedBytes {
	if dict == unsafe { nil } || !dict.valid {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized dictionary')
	}
	limits.validate()!
	if u64(data.len) > limits.max_input_bytes {
		return errors.new_literal(err_input_too_large, .limit_exceeded, 'input exceeds max_input_bytes')
	}
	mut bt := BudgetTracker{
		has_budget:       false
		max_memory_bytes: limits.max_memory_bytes
	}
	out := lz4_decode_frame(data, limits, dict, mut bt)!
	return OwnedBytes{
		data: out
	}
}
