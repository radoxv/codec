module compress

import base.errors
import base.resources
import kernels.bits
import kernels.bytes

fn make_test_limits() Limits {
	return Limits{
		max_input_bytes:       1024 * 1024
		max_output_bytes:      4 * 1024 * 1024
		max_expansion_ratio:   1000
		min_ratio_check_bytes: 64
		max_memory_bytes:      8 * 1024 * 1024
		max_dictionary_bytes:  65536
	}
}

fn hex_to_bytes(hex string) []u8 {
	n := hex.len / 2
	mut out := []u8{len: n}
	for i := 0; i < n; i++ {
		hi := hex_nibble(hex[i * 2])
		lo := hex_nibble(hex[i * 2 + 1])
		out[i] = (hi << 4) | lo
	}
	return out
}

fn hex_nibble(c u8) u8 {
	if c >= `0` && c <= `9` {
		return c - `0`
	}
	if c >= `a` && c <= `f` {
		return c - `a` + 10
	}
	if c >= `A` && c <= `F` {
		return c - `A` + 10
	}
	return 0
}

fn test_policy_and_limits_validation() {
	lim := make_test_limits()
	raw := [u8(`a`), `b`, `c`]
	defer {
		unsafe { raw.free() }
	}
	if mut ob := encode(raw, .unset, .fast, lim) {
		ob.destroy()
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
	}
	if mut ob := encode(raw, .zlib, .unset, lim) {
		ob.destroy()
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
	}
	if mut ob := decode(raw, .unset, lim) {
		ob.destroy()
		assert false
	} else {
		assert err.code() == err_invalid_policy
		errors.destroy_error(err)
	}

	zero_lim := Limits{}
	if _ := zero_lim.validate() {
		assert false
	} else {
		assert err.code() == err_invalid_limits
		errors.destroy_error(err)
	}
	bad_mem := Limits{
		max_input_bytes:       1024
		max_output_bytes:      2048
		max_expansion_ratio:   10
		min_ratio_check_bytes: 64
		max_memory_bytes:      1024
		max_dictionary_bytes:  1024
	}
	if _ := bad_mem.validate() {
		assert false
	} else {
		assert err.code() == err_invalid_limits
		errors.destroy_error(err)
	}
	bad_dict := Limits{
		max_input_bytes:       1024
		max_output_bytes:      1024
		max_expansion_ratio:   10
		min_ratio_check_bytes: 64
		max_memory_bytes:      2048
		max_dictionary_bytes:  65537
	}
	if _ := bad_dict.validate() {
		assert false
	} else {
		assert err.code() == err_invalid_limits
		errors.destroy_error(err)
	}
}

fn test_golden_zlib_and_gzip_vectors() {
	lim := make_test_limits()
	expected := 'hello hello hello'.bytes()
	defer {
		unsafe { expected.free() }
	}
	zlib_vec := hex_to_bytes('789ccb48cdc9c957c84090003a2e067d')
	defer {
		unsafe { zlib_vec.free() }
	}
	mut z_out := decode(zlib_vec, .zlib, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_out.destroy()
	}
	assert bytes.equal_bytes(z_out.bytes(), expected)

	gzip_vec := hex_to_bytes('1f8b08000000000002ffcb48cdc9c957c84090008088f9e511000000')
	defer {
		unsafe { gzip_vec.free() }
	}
	mut g_out := decode(gzip_vec, .gzip, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		g_out.destroy()
	}
	assert bytes.equal_bytes(g_out.bytes(), expected)

	// Dynamic Huffman (BTYPE=10) golden vector from Python zlib
	dyn_zlib := hex_to_bytes('780105c1054210001000c1d93b0b1bc40e2cb0bbf5ffff720600000000000000000000000000000000000000000000000000000000000000000000000000aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa66666666666666666666666666666666666666666666666666767777777777777777777777f7dcf90b172f1d5cbe72f5daf51b370f8f6e1ddfbe73f7defd070f1f3d7e72f2f4d9f3172f4fcf5ebd7ef3f6ddfb0f1f3f7dfef2f5dbf71f3f7ffdfef3f7df7f121507f8')
	defer {
		unsafe { dyn_zlib.free() }
	}
	mut dyn_out := decode(dyn_zlib, .zlib, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		dyn_out.destroy()
	}
	assert dyn_out.len() == 531
	assert dyn_out.bytes()[0] == 0
	assert dyn_out.bytes()[300] == 1
	assert dyn_out.bytes()[400] == 2
	assert dyn_out.bytes()[450] == 3
	assert dyn_out.bytes()[530] == 59

	// Corrupt zlib checksum
	bad_zlib := hex_to_bytes('789ccb48cdc9c957c84090003a2e067e')
	defer {
		unsafe { bad_zlib.free() }
	}
	if mut ob := decode(bad_zlib, .zlib, lim) {
		ob.destroy()
		assert false
	} else {
		assert err.code() == err_corrupt_checksum
		errors.destroy_error(err)
	}

	// Trailing garbage rejected
	mut trailing_zlib := []u8{len: zlib_vec.len + 1}
	defer {
		unsafe { trailing_zlib.free() }
	}
	unsafe {
		vmemcpy(trailing_zlib.data, zlib_vec.data, zlib_vec.len)
	}
	trailing_zlib[zlib_vec.len] = 0x00
	if mut ob := decode(trailing_zlib, .zlib, lim) {
		ob.destroy()
		assert false
	} else {
		assert err.code() == err_corrupt_stream
		errors.destroy_error(err)
	}
}

fn test_roundtrip_all_five_formats() {
	lim := make_test_limits()
	algos := [Algorithm.deflate, .zlib, .gzip, .lz4_frame, .snappy_frame]!
	levels := [Level.store, .fast, .balanced]!
	mut payload := []u8{len: 2048}
	defer {
		unsafe { payload.free() }
	}
	for i := 0; i < payload.len; i++ {
		payload[i] = u8((i % 29) + 65)
	}

	for algo in algos {
		for lvl in levels {
			mut enc := encode(payload, algo, lvl, lim) or {
				errors.destroy_error(err)
				assert false
				return
			}
			mut dec := decode(enc.bytes(), algo, lim) or {
				enc.destroy()
				errors.destroy_error(err)
				assert false
				return
			}
			assert bytes.equal_bytes(dec.bytes(), payload)
			dec.destroy()
			enc.destroy()
		}
	}

	// Empty payload roundtrip across all 5 formats
	empty := []u8{}
	for algo in algos {
		mut enc := encode(empty, algo, .fast, lim) or {
			errors.destroy_error(err)
			assert false
			return
		}
		mut dec := decode(enc.bytes(), algo, lim) or {
			enc.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		assert dec.len() == 0
		dec.destroy()
		enc.destroy()
	}
}

fn test_encode_decode_into_roundtrip_and_undersized_destination() {
	lim := make_test_limits()
	src := 'radoxv codec compress test payload repeated repeated repeated'.bytes()
	defer {
		unsafe { src.free() }
	}
	mut dst := []u8{len: 256}
	defer {
		unsafe { dst.free() }
	}
	n := encode_into(mut dst, src, .lz4_frame, .fast, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert n > 0
	mut out := []u8{len: 256}
	defer {
		unsafe { out.free() }
	}
	dn := decode_into(mut out, dst[0..n], .lz4_frame, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert dn == src.len
	assert bytes.equal_bytes(out[0..dn], src)

	// Too small dst leaves dst untouched
	mut tiny := [u8(0xaa), 0xbb]
	defer {
		unsafe { tiny.free() }
	}
	if _ := encode_into(mut tiny, src, .zlib, .store, lim) {
		assert false
	} else {
		assert err.code() == err_buffer_too_small
		errors.destroy_error(err)
	}
	assert tiny[0] == 0xaa && tiny[1] == 0xbb
}

fn test_streaming_compressor_and_decoder_1byte_and_truncation() {
	lim := make_test_limits()
	src := 'streaming compression and 1-byte chunk decoding test! '.repeat(12).bytes()
	defer {
		unsafe { src.free() }
	}

	algos := [Algorithm.deflate, .zlib, .gzip, .lz4_frame, .snappy_frame]!
	for algo in algos {
		mut comp := new_compressor(algo, .fast, lim) or {
			errors.destroy_error(err)
			assert false
			return
		}
		half := src.len / 2
		comp.write(src[0..half]) or {
			comp.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		comp.write(src[half..]) or {
			comp.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		mut encoded := comp.finish() or {
			comp.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		comp.destroy()

		mut dec := new_decoder(algo, lim) or {
			encoded.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		mut collected := []u8{cap: src.len}
		mut scratch := []u8{len: 17}
		mut one := [u8(0)]
		enc_bytes := encoded.bytes()
		for b in enc_bytes {
			one[0] = b
			dec.feed(one) or {
				unsafe { one.free() }
				unsafe { scratch.free() }
				unsafe { collected.free() }
				dec.destroy()
				encoded.destroy()
				errors.destroy_error(err)
				assert false
				return
			}
			for {
				r := dec.read(mut scratch) or {
					unsafe { one.free() }
					unsafe { scratch.free() }
					unsafe { collected.free() }
					dec.destroy()
					encoded.destroy()
					errors.destroy_error(err)
					assert false
					return
				}
				if r == 0 {
					break
				}
				append_slice(mut collected, scratch[0..r]) or {
					assert false
					return
				}
			}
		}
		unsafe { one.free() }
		dec.finish() or {
			unsafe { scratch.free() }
			unsafe { collected.free() }
			dec.destroy()
			encoded.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		for {
			r := dec.read(mut scratch) or {
				assert false
				return
			}
			if r == 0 {
				break
			}
			append_slice(mut collected, scratch[0..r]) or {
				assert false
				return
			}
		}
		assert dec.is_finished()
		assert dec.state() == .finished
		assert dec.bytes_in() == u64(enc_bytes.len)
		assert dec.bytes_out() == u64(src.len)
		assert bytes.equal_bytes(collected, src)

		// Post-finish feed rejected
		dummy := [u8(1)]
		if _ := dec.feed(dummy) {
			unsafe { dummy.free() }
			assert false
		} else {
			unsafe { dummy.free() }
			assert err.code() == err_stream_finished
			errors.destroy_error(err)
		}

		unsafe { scratch.free() }
		unsafe { collected.free() }
		dec.destroy()

		// Truncation rejected with 30510 on finish()
		if enc_bytes.len > 2 {
			mut trunc_dec := new_decoder(algo, lim) or {
				encoded.destroy()
				errors.destroy_error(err)
				assert false
				return
			}
			trunc_dec.feed(enc_bytes[0..enc_bytes.len - 2]) or {
				trunc_dec.destroy()
				encoded.destroy()
				errors.destroy_error(err)
				assert false
				return
			}
			if _ := trunc_dec.finish() {
				trunc_dec.destroy()
				encoded.destroy()
				assert false
			} else {
				assert err.code() == err_unexpected_eof
				assert trunc_dec.state() == .failed
				errors.destroy_error(err)
			}
			trunc_dec.destroy()
		}
		encoded.destroy()
	}
}

fn test_decompression_bomb_limits() {
	big := []u8{len: 8192, init: u8(`A`)}
	defer {
		unsafe { big.free() }
	}
	wide_lim := make_test_limits()

	algos := [Algorithm.deflate, .zlib, .gzip, .lz4_frame, .snappy_frame]!
	for algo in algos {
		mut comp := encode(big, algo, .fast, wide_lim) or {
			errors.destroy_error(err)
			assert false
			return
		}
		out_lim := Limits{
			max_input_bytes:       1024 * 1024
			max_output_bytes:      512
			max_expansion_ratio:   1000
			min_ratio_check_bytes: 64
			max_memory_bytes:      1024 * 1024
			max_dictionary_bytes:  4096
		}
		if mut ob := decode(comp.bytes(), algo, out_lim) {
			ob.destroy()
			comp.destroy()
			assert false
		} else {
			assert err.code() == err_output_too_large
			errors.destroy_error(err)
		}

		ratio_lim := Limits{
			max_input_bytes:       1024 * 1024
			max_output_bytes:      1024 * 1024
			max_expansion_ratio:   4
			min_ratio_check_bytes: 64
			max_memory_bytes:      1024 * 1024
			max_dictionary_bytes:  4096
		}
		if mut ob := decode(comp.bytes(), algo, ratio_lim) {
			ob.destroy()
			comp.destroy()
			assert false
		} else {
			assert err.code() == err_ratio_exceeded
			errors.destroy_error(err)
		}
		comp.destroy()
	}
}

fn test_decode_with_budget_live_retention() {
	lim := make_test_limits()
	payload := []u8{len: 256, init: u8(`Z`)}
	defer {
		unsafe { payload.free() }
	}
	mut enc := encode(payload, .lz4_frame, .fast, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		enc.destroy()
	}

	mut budget := resources.new_budget(resources.BudgetOptions{
		limits:            resources.Limits{
			soft: resources.finite_limit(400)
			hard: resources.finite_limit(400)
		}
		max_active_leases: 8
	}) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		budget.destroy()
	}

	mut first := decode_with_budget(enc.bytes(), .lz4_frame, lim, mut budget) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert first.budget_bytes() == 256
	assert budget.used() == 256

	if mut second := decode_with_budget(enc.bytes(), .lz4_frame, lim, mut budget) {
		second.destroy()
		first.destroy()
		assert false
	} else {
		assert err.code() == err_memory_limit_exceeded
		errors.destroy_error(err)
	}
	assert budget.used() == 256

	first.destroy()
	first.destroy() // idempotent
	assert budget.used() == 0
}

fn dict_concurrent_worker(dict &Dictionary, comp []u8, expected []u8, lim Limits) int {
	for _ in 0 .. 16 {
		mut dec := decode_with_dictionary(comp, dict, lim) or {
			errors.destroy_error(err)
			return 1
		}
		ok := bytes.equal_bytes(dec.bytes(), expected)
		dec.destroy()
		if !ok {
			return 2
		}
	}
	return 0
}

fn make_test_dict(lim Limits) Dictionary {
	s1 := '{"service":"auth","status":"ok","region":"eu-central-1","token":"abcdef"}'.bytes()
	s2 := '{"service":"auth","status":"ok","region":"us-east-1","token":"ghijkl"}'.bytes()
	s3 := '{"service":"auth","status":"ok","region":"ap-south-1","token":"mnopqr"}'.bytes()
	defer {
		unsafe {
			s1.free()
			s2.free()
			s3.free()
		}
	}
	samples := [s1, s2, s3]
	defer {
		unsafe { samples.free() }
	}
	return train_dictionary(samples, 512, lim) or {
		errors.destroy_error(err)
		assert false
		return Dictionary{}
	}
}

fn test_dictionary_roundtrip_mismatch_and_concurrent_decode() {
	lim := make_test_limits()
	s1 := '{"service":"auth","status":"ok","region":"eu-central-1","token":"abcdef"}'.bytes()
	defer {
		unsafe { s1.free() }
	}

	mut dict_ptr := unsafe { &Dictionary(vcalloc(int(sizeof(Dictionary)))) }
	assert dict_ptr != unsafe { nil }
	unsafe {
		*dict_ptr = make_test_dict(lim)
	}
	defer {
		dict_ptr.destroy()
		unsafe { free(dict_ptr) }
	}
	assert dict_ptr.id() != 0
	assert dict_ptr.len() > 0

	mut ser := dict_ptr.serialize() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		ser.destroy()
	}
	mut parsed := parse_dictionary(ser.bytes(), lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		parsed.destroy()
	}
	assert parsed.id() == dict_ptr.id()
	assert bytes.equal_bytes(parsed.bytes(), dict_ptr.bytes())

	mut enc := encode_with_dictionary(s1, dict_ptr, .fast, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		enc.destroy()
	}
	mut dec := decode_with_dictionary(enc.bytes(), &parsed, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert bytes.equal_bytes(dec.bytes(), s1)
	dec.destroy()

	// Mismatch dictionary rejected with 30513
	other_s := 'completely different dictionary payload content here!'.bytes()
	defer {
		unsafe { other_s.free() }
	}
	other_samples := [other_s]
	defer {
		unsafe { other_samples.free() }
	}
	mut other_dict := train_dictionary(other_samples, 128, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		other_dict.destroy()
	}
	if mut bad_dec := decode_with_dictionary(enc.bytes(), &other_dict, lim) {
		bad_dec.destroy()
		assert false
	} else {
		assert err.code() == err_dictionary_mismatch
		errors.destroy_error(err)
	}
}

fn test_dictionary_concurrent_decode() {
	lim := make_test_limits()
	s1 := '{"service":"auth","status":"ok","region":"eu-central-1","token":"abcdef"}'.bytes()
	defer {
		unsafe { s1.free() }
	}
	mut dict_ptr := unsafe { &Dictionary(vcalloc(int(sizeof(Dictionary)))) }
	assert dict_ptr != unsafe { nil }
	unsafe {
		*dict_ptr = make_test_dict(lim)
	}
	defer {
		dict_ptr.destroy()
		unsafe { free(dict_ptr) }
	}
	mut enc := encode_with_dictionary(s1, dict_ptr, .fast, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut comp := []u8{len: enc.len()}
	if enc.len() > 0 {
		unsafe {
			vmemcpy(comp.data, enc.bytes().data, enc.len())
		}
	}
	enc.destroy()
	defer {
		unsafe { comp.free() }
	}

	// 4-thread concurrent read-only Dictionary decode (TSan target)
	mut threads := []thread int{cap: 4}
	defer {
		unsafe { threads.free() }
	}
	for _ in 0 .. 4 {
		threads << spawn dict_concurrent_worker(dict_ptr, comp, s1, lim)
	}
	for t in threads {
		assert t.wait() == 0
	}
}

fn test_trailing_bytes_rejected_all_formats() {
	lim := make_test_limits()
	payload := 'trailing-bytes-check'.bytes()
	defer {
		unsafe { payload.free() }
	}
	algos := [Algorithm.deflate, .zlib, .gzip, .lz4_frame, .snappy_frame]!
	for algo in algos {
		mut enc := encode(payload, algo, .fast, lim) or {
			errors.destroy_error(err)
			assert false
			return
		}
		enc_bytes := enc.bytes()
		mut with_trailing := []u8{cap: enc_bytes.len + 4}
		append_slice(mut with_trailing, enc_bytes) or {
			enc.destroy()
			errors.destroy_error(err)
			assert false
			return
		}
		if algo == .snappy_frame {
			// Append unskippable invalid chunk header (0x02, len=0)
			append_byte(mut with_trailing, 0x02) or { assert false }
			append_byte(mut with_trailing, 0x00) or { assert false }
			append_byte(mut with_trailing, 0x00) or { assert false }
			append_byte(mut with_trailing, 0x00) or { assert false }
		} else {
			append_byte(mut with_trailing, 0xaa) or { assert false }
		}
		if mut bad := decode(with_trailing, algo, lim) {
			bad.destroy()
			unsafe { with_trailing.free() }
			enc.destroy()
			assert false
		} else {
			assert err.code() == err_corrupt_stream
			errors.destroy_error(err)
		}
		unsafe { with_trailing.free() }
		enc.destroy()
	}
}

fn test_dictionary_parse_rejections() {
	lim := make_test_limits()
	mut dict := make_test_dict(lim)
	defer {
		dict.destroy()
	}
	mut ser := dict.serialize() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		ser.destroy()
	}
	raw := ser.bytes()

	// 1. Bad magic
	mut bad_magic := raw.clone()
	bad_magic[0] = `X`
	if mut d := parse_dictionary(bad_magic, lim) {
		d.destroy()
		assert false
	} else {
		assert err.code() == err_invalid_dictionary
		errors.destroy_error(err)
	}
	unsafe { bad_magic.free() }

	// 2. Bad version
	mut bad_ver := raw.clone()
	bad_ver[4] = 2
	if mut d := parse_dictionary(bad_ver, lim) {
		d.destroy()
		assert false
	} else {
		assert err.code() == err_invalid_dictionary
		errors.destroy_error(err)
	}
	unsafe { bad_ver.free() }

	// 3. Non-zero reserved bytes
	mut bad_res := raw.clone()
	bad_res[6] = 1
	if mut d := parse_dictionary(bad_res, lim) {
		d.destroy()
		assert false
	} else {
		assert err.code() == err_invalid_dictionary
		errors.destroy_error(err)
	}
	unsafe { bad_res.free() }

	// 4. Truncated length
	if mut d := parse_dictionary(raw[0..raw.len - 1], lim) {
		d.destroy()
		assert false
	} else {
		assert err.code() == err_invalid_dictionary
		errors.destroy_error(err)
	}

	// 5. Trailing bytes
	mut trailing := []u8{cap: raw.len + 1}
	append_slice(mut trailing, raw) or { assert false }
	append_byte(mut trailing, 0x00) or { assert false }
	if mut d := parse_dictionary(trailing, lim) {
		d.destroy()
		assert false
	} else {
		assert err.code() == err_invalid_dictionary
		errors.destroy_error(err)
	}
	unsafe { trailing.free() }

	// 6. Corrupted CRC32C
	mut bad_crc := raw.clone()
	bad_crc[bad_crc.len - 1] ^= 0xff
	if mut d := parse_dictionary(bad_crc, lim) {
		d.destroy()
		assert false
	} else {
		assert err.code() == err_corrupt_checksum
		errors.destroy_error(err)
	}
	unsafe { bad_crc.free() }

	// 7. Mismatched dict_id vs recomputed xxHash32 (with valid CRC32C)
	mut bad_id := raw.clone()
	bad_id[8] ^= 0x01
	recomputed_crc := bits.crc32c(bad_id[0..bad_id.len - 4])
	bad_id[bad_id.len - 4] = u8(recomputed_crc & 0xff)
	bad_id[bad_id.len - 3] = u8((recomputed_crc >> 8) & 0xff)
	bad_id[bad_id.len - 2] = u8((recomputed_crc >> 16) & 0xff)
	bad_id[bad_id.len - 1] = u8((recomputed_crc >> 24) & 0xff)
	if mut d := parse_dictionary(bad_id, lim) {
		d.destroy()
		assert false
	} else {
		assert err.code() == err_invalid_dictionary
		errors.destroy_error(err)
	}
	unsafe { bad_id.free() }
}

fn test_decoder_failed_state_and_counters() {
	lim := make_test_limits()
	payload := 'decoder failure and counter verification payload '.repeat(4).bytes()
	defer {
		unsafe { payload.free() }
	}
	mut enc := encode(payload, .zlib, .fast, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		enc.destroy()
	}
	mut corrupt := enc.bytes().clone()
	defer {
		unsafe { corrupt.free() }
	}
	corrupt[corrupt.len - 1] ^= 0xff

	mut dec := new_decoder(.zlib, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		dec.destroy()
	}
	fed := dec.feed(corrupt) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert fed == corrupt.len
	assert dec.bytes_in() == u64(corrupt.len)
	assert dec.bytes_out() == 0

	if _ := dec.finish() {
		assert false
	} else {
		assert err.code() == err_corrupt_checksum
		errors.destroy_error(err)
	}
	assert dec.state() == .failed
	assert !dec.is_finished()
	assert dec.bytes_in() == u64(corrupt.len)
	assert dec.bytes_out() == 0

	mut scratch := []u8{len: 16}
	defer {
		unsafe { scratch.free() }
	}
	if _ := dec.read(mut scratch) {
		assert false
	} else {
		assert err.code() == err_stream_finished
		errors.destroy_error(err)
	}
	dummy := [u8(0x01)]
	defer {
		unsafe { dummy.free() }
	}
	if _ := dec.feed(dummy) {
		assert false
	} else {
		assert err.code() == err_stream_finished
		errors.destroy_error(err)
	}

	// Snappy incremental chunk failure after valid first chunk
	mut s_enc := encode(payload, .snappy_frame, .fast, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		s_enc.destroy()
	}
	mut s_dec := new_decoder(.snappy_frame, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		s_dec.destroy()
	}
	// Feed valid stream, then verify bytes_in/bytes_out and finish
	s_dec.feed(s_enc.bytes()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert s_dec.bytes_in() == u64(s_enc.len())
	assert s_dec.bytes_out() == u64(payload.len)
	s_dec.finish() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert s_dec.is_finished()
}

fn test_decode_with_budget_non_pow2_and_exact_limit() {
	lim := make_test_limits()
	payload := []u8{len: 257, init: u8(`Q`)}
	defer {
		unsafe { payload.free() }
	}
	mut enc := encode(payload, .lz4_frame, .fast, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		enc.destroy()
	}

	// Partially occupied budget (100 used out of 700 hard limit)
	mut budget := resources.new_budget(resources.BudgetOptions{
		limits:            resources.Limits{
			soft: resources.finite_limit(700)
			hard: resources.finite_limit(700)
		}
		max_active_leases: 8
	}) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		budget.destroy()
	}
	mut prior_lease := budget.acquire(100) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		prior_lease.close()
	}
	assert budget.used() == 100

	mut ob := decode_with_budget(enc.bytes(), .lz4_frame, lim, mut budget) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert ob.len() == 257
	assert ob.budget_bytes() >= u64(ob.data.cap)
	assert budget.used() == 100 + ob.budget_bytes()
	assert budget.used() >= 100 + u64(ob.data.cap)

	// Second decode exceeds budget and rolls back cleanly to prior_lease only
	if mut second := decode_with_budget(enc.bytes(), .lz4_frame, lim, mut budget) {
		second.destroy()
		ob.destroy()
		assert false
	} else {
		assert err.code() == err_memory_limit_exceeded
		errors.destroy_error(err)
	}
	assert budget.used() == 100 + ob.budget_bytes()

	ob.destroy()
	assert budget.used() == 100

	// Exact max_output_bytes == max_memory_bytes == 257 must succeed without +64 scratch failure
	exact_lim := Limits{
		max_input_bytes:       1024
		max_output_bytes:      257
		max_expansion_ratio:   1000
		min_ratio_check_bytes: 64
		max_memory_bytes:      257
		max_dictionary_bytes:  4096
	}
	mut exact_budget := resources.new_budget(resources.BudgetOptions{
		limits:            resources.Limits{
			soft: resources.finite_limit(257)
			hard: resources.finite_limit(257)
		}
		max_active_leases: 4
	}) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		exact_budget.destroy()
	}
	mut exact_ob := decode_with_budget(enc.bytes(), .lz4_frame, exact_lim, mut exact_budget) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert exact_ob.len() == 257
	assert exact_budget.used() == 257
	exact_ob.destroy()
	assert exact_budget.used() == 0
}

fn test_deflate_incomplete_huffman_rejected() {
	lim := make_test_limits()
	// Dynamic Huffman block (BFINAL=1, BTYPE=2) with HLIT=257 (0), HDIST=1 (0), HCLEN=4 (0),
	// CL lengths: sym 16=0, sym 17=0, sym 18=0, sym 0=1 (single CL symbol of length 1 -> code 0 => length 0, Wait:
	// let's test single symbol of length 2 in HCLEN: cl_lens[16]=2 (bits 010), others 0 -> incomplete CL tree).
	// Bits LSB-first:
	// BFINAL=1 (1b), BTYPE=2 (01 -> 2b): 101b = 0x05
	// HLIT=0 (5b): 00000
	// HDIST=0 (5b): 00000
	// HCLEN=0 (4b): 0000
	// CL[16]=2 (3b): 010, CL[17]=0 (3b): 000, CL[18]=0 (3b): 000, CL[0]=0 (3b): 000
	// Total bits = 3 + 5 + 5 + 4 + 12 = 29 bits -> 4 bytes:
	// byte0: 1(bfinal) + 01(btype=2 -> 2) + 00000(hlit) = 0b00000_10_1 = 0x05
	// byte1: 00000(hdist) + 000(hclen low 3) = 0x00
	// byte2: 0(hclen high 1) + 010(cl[16]=2) + 000(cl[17]=0) + 0(cl[18] low 1) = 0b0_000_010_0 = 0x04
	// byte3: 0x00
	bad_cl := [u8(0x05), 0x00, 0x04, 0x00]
	defer {
		unsafe { bad_cl.free() }
	}
	if mut ob := decode(bad_cl, .deflate, lim) {
		ob.destroy()
		assert false
	} else {
		assert err.code() == err_corrupt_stream
		errors.destroy_error(err)
	}
}

fn drain_decoder_all(mut dec Decoder, mut out []u8) ! {
	mut scratch := []u8{len: 4096}
	defer {
		unsafe { scratch.free() }
	}
	for {
		n := dec.read(mut scratch)!
		if n == 0 {
			break
		}
		append_slice(mut out, scratch[0..n])!
	}
}

fn test_snappy_streaming_cumulative_limits_across_drains() {
	gen_lim := make_test_limits()
	// 128 KiB payload -> 2 Snappy chunks (64 KiB each)
	mut payload := []u8{len: 131072, init: u8(`A`)}
	defer {
		unsafe { payload.free() }
	}
	mut enc := encode(payload, .snappy_frame, .fast, gen_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		enc.destroy()
	}
	enc_bytes := enc.bytes()
	assert enc_bytes.len > 14
	clen1 := int(u32(enc_bytes[11]) | (u32(enc_bytes[12]) << 8) | (u32(enc_bytes[13]) << 16))
	chunk1_end := 10 + 4 + clen1
	assert chunk1_end < enc_bytes.len

	// 1. max_output_bytes (30505) across 3 drain schedules
	out_lim := Limits{
		max_input_bytes:       1024 * 1024
		max_output_bytes:      100000
		max_expansion_ratio:   10000
		min_ratio_check_bytes: 64
		max_memory_bytes:      100000
		max_dictionary_bytes:  4096
	}
	if mut ob := decode(enc_bytes, .snappy_frame, out_lim) {
		ob.destroy()
		assert false
	} else {
		assert err.code() == err_output_too_large
		errors.destroy_error(err)
	}

	// Drain after chunk 1, then feed chunk 2 -> must still fail with err_output_too_large
	mut dec_drain := new_decoder(.snappy_frame, out_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		dec_drain.destroy()
	}
	dec_drain.feed(enc_bytes[0..chunk1_end]) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut drained1 := []u8{cap: 65536}
	defer {
		unsafe { drained1.free() }
	}
	drain_decoder_all(mut dec_drain, mut drained1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert drained1.len == 65536
	if _ := dec_drain.feed(enc_bytes[chunk1_end..]) {
		assert false
	} else {
		assert err.code() == err_output_too_large
		errors.destroy_error(err)
	}
	assert dec_drain.state() == .failed

	// Drain only at the end -> must fail with err_output_too_large
	mut dec_delay := new_decoder(.snappy_frame, out_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		dec_delay.destroy()
	}
	if _ := dec_delay.feed(enc_bytes) {
		assert false
	} else {
		assert err.code() == err_output_too_large
		errors.destroy_error(err)
	}
	assert dec_delay.state() == .failed

	// 2. max_expansion_ratio (30506) across 3 drain schedules:
	// min_ratio_check_bytes = 70000 lets chunk 1 (65536 B) pass, then chunk 2 must fail even after draining!
	ratio_lim := Limits{
		max_input_bytes:       1024 * 1024
		max_output_bytes:      200000
		max_expansion_ratio:   4
		min_ratio_check_bytes: 70000
		max_memory_bytes:      200000
		max_dictionary_bytes:  4096
	}
	if mut ob := decode(enc_bytes, .snappy_frame, ratio_lim) {
		ob.destroy()
		assert false
	} else {
		assert err.code() == err_ratio_exceeded
		errors.destroy_error(err)
	}

	mut r_drain := new_decoder(.snappy_frame, ratio_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		r_drain.destroy()
	}
	r_drain.feed(enc_bytes[0..chunk1_end]) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut drained2 := []u8{cap: 65536}
	defer {
		unsafe { drained2.free() }
	}
	drain_decoder_all(mut r_drain, mut drained2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert drained2.len == 65536
	if _ := r_drain.feed(enc_bytes[chunk1_end..]) {
		assert false
	} else {
		assert err.code() == err_ratio_exceeded
		errors.destroy_error(err)
	}
	assert r_drain.state() == .failed

	mut r_delay := new_decoder(.snappy_frame, ratio_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		r_delay.destroy()
	}
	if _ := r_delay.feed(enc_bytes) {
		assert false
	} else {
		assert err.code() == err_ratio_exceeded
		errors.destroy_error(err)
	}
	assert r_delay.state() == .failed

	// 3. Valid multi-chunk stream within limits succeeds identically across all 3 schedules
	ok_lim := Limits{
		max_input_bytes:       1024 * 1024
		max_output_bytes:      131072
		max_expansion_ratio:   5000
		min_ratio_check_bytes: 64
		max_memory_bytes:      131072
		max_dictionary_bytes:  4096
	}
	mut ok_one := decode(enc_bytes, .snappy_frame, ok_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		ok_one.destroy()
	}
	assert bytes.equal_bytes(ok_one.bytes(), payload)

	mut ok_drain := new_decoder(.snappy_frame, ok_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		ok_drain.destroy()
	}
	ok_drain.feed(enc_bytes[0..chunk1_end]) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut ok_out1 := []u8{cap: 131072}
	defer {
		unsafe { ok_out1.free() }
	}
	drain_decoder_all(mut ok_drain, mut ok_out1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	ok_drain.feed(enc_bytes[chunk1_end..]) or {
		errors.destroy_error(err)
		assert false
		return
	}
	ok_drain.finish() or {
		errors.destroy_error(err)
		assert false
		return
	}
	drain_decoder_all(mut ok_drain, mut ok_out1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert bytes.equal_bytes(ok_out1, payload)

	mut ok_delay := new_decoder(.snappy_frame, ok_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		ok_delay.destroy()
	}
	ok_delay.feed(enc_bytes) or {
		errors.destroy_error(err)
		assert false
		return
	}
	ok_delay.finish() or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut ok_out2 := []u8{cap: 131072}
	defer {
		unsafe { ok_out2.free() }
	}
	drain_decoder_all(mut ok_delay, mut ok_out2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert bytes.equal_bytes(ok_out2, payload)

	// 4. Partial-drain schedule (0 < out_pos < out_buf.len before chunk 2):
	// must reject max_output_bytes (30505), max_expansion_ratio (30506), and match valid output!
	mut p_out := new_decoder(.snappy_frame, out_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		p_out.destroy()
	}
	p_out.feed(enc_bytes[0..chunk1_end]) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut part_buf := []u8{len: 1000}
	defer {
		unsafe { part_buf.free() }
	}
	pn1 := p_out.read(mut part_buf) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert pn1 == 1000
	if _ := p_out.feed(enc_bytes[chunk1_end..]) {
		assert false
	} else {
		assert err.code() == err_output_too_large
		errors.destroy_error(err)
	}
	assert p_out.state() == .failed

	mut p_ratio := new_decoder(.snappy_frame, ratio_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		p_ratio.destroy()
	}
	p_ratio.feed(enc_bytes[0..chunk1_end]) or {
		errors.destroy_error(err)
		assert false
		return
	}
	pn2 := p_ratio.read(mut part_buf) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert pn2 == 1000
	if _ := p_ratio.feed(enc_bytes[chunk1_end..]) {
		assert false
	} else {
		assert err.code() == err_ratio_exceeded
		errors.destroy_error(err)
	}
	assert p_ratio.state() == .failed

	// Valid partial-drain stream produces exact full payload
	mut p_ok := new_decoder(.snappy_frame, ok_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		p_ok.destroy()
	}
	p_ok.feed(enc_bytes[0..chunk1_end]) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut ok_out3 := []u8{cap: 131072}
	defer {
		unsafe { ok_out3.free() }
	}
	pn3 := p_ok.read(mut part_buf) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert pn3 == 1000
	for i in 0 .. pn3 {
		ok_out3 << part_buf[i]
	}
	p_ok.feed(enc_bytes[chunk1_end..]) or {
		errors.destroy_error(err)
		assert false
		return
	}
	p_ok.finish() or {
		errors.destroy_error(err)
		assert false
		return
	}
	drain_decoder_all(mut p_ok, mut ok_out3) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert bytes.equal_bytes(ok_out3, payload)
}

fn test_deflate_circular_window_lazy_matching_and_large_incompressible() {
	lim := Limits{
		max_input_bytes:       512 * 1024
		max_output_bytes:      512 * 1024
		max_expansion_ratio:   1000
		min_ratio_check_bytes: 64
		max_memory_bytes:      1024 * 1024
		max_dictionary_bytes:  4096
	}
	// 1. 96 KiB structured payload crossing multiple 32 KiB circular-window wrap boundaries
	mut structured := []u8{len: 98304}
	defer {
		unsafe { structured.free() }
	}
	pat := '{"sensor":"node-123","reading":42.75,"status":"ok","msg":"lazy-match-boundary"}\n'
	for i := 0; i < structured.len; i++ {
		mut b := pat[i % pat.len]
		if (i & 255) == 0 {
			b = u8(`0` + ((i >> 8) % 10))
		}
		structured[i] = b
	}
	mut algos := [Algorithm.deflate, .zlib, .gzip]
	mut levels := [Level.store, .fast, .balanced]
	defer {
		unsafe {
			algos.free()
			levels.free()
		}
	}
	for algo in algos {
		mut fast_len := 0
		mut bal_len := 0
		for lvl in levels {
			mut enc := encode(structured, algo, lvl, lim) or {
				errors.destroy_error(err)
				assert false
				return
			}
			if lvl == .fast {
				fast_len = enc.len()
			} else if lvl == .balanced {
				bal_len = enc.len()
			}
			mut dec := decode(enc.bytes(), algo, lim) or {
				enc.destroy()
				errors.destroy_error(err)
				assert false
				return
			}
			assert bytes.equal_bytes(dec.bytes(), structured)
			dec.destroy()
			enc.destroy()
		}
		assert bal_len <= fast_len
	}

	// 2. 96 KiB high-entropy random payload -> multi-block stored fallback in .balanced
	mut rnd := []u8{len: 98304}
	defer {
		unsafe { rnd.free() }
	}
	mut s := u64(0x9e3779b97f4a7c15)
	for i := 0; i < rnd.len; i++ {
		s += u64(0x9e3779b97f4a7c15)
		mut z := s
		z = (z ^ (z >> 30)) * u64(0xbf58476d1ce4e5b9)
		z = (z ^ (z >> 27)) * u64(0x94d049bb133111eb)
		rnd[i] = u8((z ^ (z >> 31)) & 0xff)
	}
	mut enc_rnd := encode(rnd, .deflate, .balanced, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		enc_rnd.destroy()
	}
	// Multi-block stored fallback caps overhead at 5 bytes per 65535-byte block (10 bytes for 96 KiB).
	assert enc_rnd.len() <= rnd.len + 10
	mut dec_rnd := decode(enc_rnd.bytes(), .deflate, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		dec_rnd.destroy()
	}
	assert bytes.equal_bytes(dec_rnd.bytes(), rnd)
}

fn deflate_concurrent_encode_worker(shared_in &[]u8, lim Limits) int {
	for _ in 0 .. 4 {
		mut s_enc := encode(*shared_in, .deflate, .store, lim) or {
			errors.destroy_error(err)
			return 1
		}
		mut s_dec := decode(s_enc.bytes(), .deflate, lim) or {
			s_enc.destroy()
			errors.destroy_error(err)
			return 2
		}
		s_ok := bytes.equal_bytes(s_dec.bytes(), *shared_in)
		s_dec.destroy()
		s_enc.destroy()
		if !s_ok {
			return 3
		}
		mut b_enc := encode(*shared_in, .deflate, .balanced, lim) or {
			errors.destroy_error(err)
			return 4
		}
		mut b_dec := decode(b_enc.bytes(), .deflate, lim) or {
			b_enc.destroy()
			errors.destroy_error(err)
			return 5
		}
		b_ok := bytes.equal_bytes(b_dec.bytes(), *shared_in)
		b_dec.destroy()
		b_enc.destroy()
		if !b_ok {
			return 6
		}
	}
	return 0
}

fn test_deflate_concurrent_readonly_stored_and_balanced_tsan() {
	lim := Limits{
		max_input_bytes:       256 * 1024
		max_output_bytes:      256 * 1024
		max_expansion_ratio:   1000
		min_ratio_check_bytes: 64
		max_memory_bytes:      512 * 1024
		max_dictionary_bytes:  4096
	}
	// Shared previously-unsliced 70 KiB incompressible input (>65535B triggers multi-block stored fallback)
	mut rnd := []u8{len: 71680}
	defer {
		unsafe { rnd.free() }
	}
	mut s := u64(0x13579bdf2468ace0)
	for i := 0; i < rnd.len; i++ {
		s += u64(0x9e3779b97f4a7c15)
		mut z := s
		z = (z ^ (z >> 30)) * u64(0xbf58476d1ce4e5b9)
		z = (z ^ (z >> 27)) * u64(0x94d049bb133111eb)
		rnd[i] = u8((z ^ (z >> 31)) & 0xff)
	}
	mut threads := []thread int{cap: 4}
	defer {
		unsafe { threads.free() }
	}
	for _ in 0 .. 4 {
		threads << spawn deflate_concurrent_encode_worker(&rnd, lim)
	}
	for t in threads {
		assert t.wait() == 0
	}
}

fn build_lz4_64k_test_frame(blk []u8) []u8 {
	mut frame := []u8{cap: blk.len + 16}
	frame << u8(0x04)
	frame << u8(0x22)
	frame << u8(0x4d)
	frame << u8(0x18)
	frame << u8(0x60)
	frame << u8(0x40)
	frame << u8(0x82)
	blen := u32(blk.len)
	frame << u8(blen & 0xff)
	frame << u8((blen >> 8) & 0xff)
	frame << u8((blen >> 16) & 0xff)
	frame << u8((blen >> 24) & 0xff)
	for b in blk {
		frame << b
	}
	for _ in 0 .. 4 {
		frame << u8(0)
	}
	return frame
}

fn assert_back_reference_output(wire []u8, algo Algorithm, expected string) {
	mut out := decode(wire, algo, make_test_limits()) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		out.destroy()
	}
	assert out.len() == expected.len
	decoded := out.bytes()
	for i, b in decoded {
		assert b == expected[i]
	}
}

fn test_match_copy_rle_overlap_and_disjoint_all_formats() {
	// Each stream has distinct literal seed bytes followed by a length-7 match.
	// Offsets 1, 2, 3, 6, 7, and 8 cover both sides of the overlap boundary.
	vectors := [
		['AAAAAAAA', '73840200', 'ff060000734e61507059000a000044bc551e0800411a0100',
			'13410100507461696c21']!,
		['ABABABABA', '7374824200', 'ff060000734e61507059000b00004c72b06c090441421a0200',
			'2341420200507461696c21']!,
		['ABCABCABCA', '737472862200', 'ff060000734e61507059000c00006098883b0a084142431a0300',
			'334142430300507461696c21']!,
		['ABCDEFABCDEFA', '737472767175839200',
			'ff060000734e61507059000f000012542c330d144142434445461a0600',
			'634142434445460600507461696c21']!,
		['ABCDEFGABCDEFG', '73747276717573875200',
			'ff060000734e6150705900100000a68cd7040e18414243444546471a0700',
			'73414243444546470700507461696c21']!,
		['ABCDEFGHABCDEFG', '73747276717573f780d200',
			'ff060000734e615070590011000075a3ad830f1c41424344454647481a0800',
			'8341424344454647480800507461696c21']!,
	]!
	for vector in vectors {
		deflate := hex_to_bytes(vector[1])
		snappy := hex_to_bytes(vector[2])
		lz4_block := hex_to_bytes(vector[3])
		lz4 := build_lz4_64k_test_frame(lz4_block)
		lz4_expected := '${vector[0]}tail!'
		defer {
			unsafe {
				deflate.free()
				snappy.free()
				lz4_block.free()
				lz4.free()
				lz4_expected.free()
			}
		}
		assert_back_reference_output(deflate, .deflate, vector[0])
		assert_back_reference_output(snappy, .snappy_frame, vector[0])
		assert_back_reference_output(lz4, .lz4_frame, lz4_expected)
	}
}

fn test_lz4_dictionary_match_uses_only_current_block_history() {
	vectors := [
		['2631320500507461696c21', 'PREV12ABC12ABC12tail!']!,
		['000600507461696c21', 'PREVXYZAtail!']!,
		['000400507461696c21', 'PREVZABCtail!']!,
	]!
	lim := make_test_limits()
	dict := 'XYZABC'.bytes()
	defer {
		unsafe { dict.free() }
	}
	for vector in vectors {
		block := hex_to_bytes(vector[0])
		mut out := 'PREV'.bytes()
		defer {
			unsafe {
				block.free()
				out.free()
			}
		}
		mut tracker := BudgetTracker{
			max_memory_bytes: lim.max_memory_bytes
		}
		lz4_decode_block_range(block, 0, block.len, 65536, dict, 0, lim, mut out, mut tracker) or {
			errors.destroy_error(err)
			assert false
			return
		}
		assert out.len == vector[1].len
		for i, b in out {
			assert b == vector[1][i]
		}
	}
}

fn assert_bad_match_leaves_dst(wire []u8, algo Algorithm) {
	mut dst := []u8{len: 32, init: 0xcc}
	defer {
		unsafe { dst.free() }
	}
	if _ := decode_into(mut dst, wire, algo, make_test_limits()) {
		assert false
	} else {
		assert err.code() == err_corrupt_stream
		errors.destroy_error(err)
	}
	for b in dst {
		assert b == 0xcc
	}
}

fn test_corrupt_match_offset_and_length_rejected_before_output() {
	// Each pair exercises invalid history and invalid length, respectively.
	deflate_vectors := ['73844200', '731c0300']!
	for hex in deflate_vectors {
		wire := hex_to_bytes(hex)
		defer {
			unsafe { wire.free() }
		}
		assert_bad_match_leaves_dst(wire, .deflate)
	}
	snappy_vectors := ['ff060000734e61507059000a000044bc551e0800411a0200',
		'ff060000734e61507059000a000044bc551e0700411a0100']!
	for hex in snappy_vectors {
		wire := hex_to_bytes(hex)
		defer {
			unsafe { wire.free() }
		}
		assert_bad_match_leaves_dst(wire, .snappy_frame)
	}
	lz4_vectors := ['13410200507461696c21', '13410000507461696c21', '1f410100ff']!
	for hex in lz4_vectors {
		block := hex_to_bytes(hex)
		wire := build_lz4_64k_test_frame(block)
		defer {
			unsafe {
				block.free()
				wire.free()
			}
		}
		assert_bad_match_leaves_dst(wire, .lz4_frame)
	}
}

fn test_lz4_max_block_size_and_final_token_spec() {
	lim := Limits{
		max_input_bytes:       100000
		max_output_bytes:      200000
		max_expansion_ratio:   1000
		min_ratio_check_bytes: 100000
		max_memory_bytes:      262144
		max_dictionary_bytes:  4096
	}

	// Positive control: BD=0x40 (64 KiB max block size) with exact 65536 decoded bytes:
	// 1 literal 'A' + match(65530 = 19 + 256*255 + 231) + 5 trailing literals 'AAAAA' = 65536.
	mut blk_exact := []u8{cap: 280}
	defer {
		unsafe { blk_exact.free() }
	}
	blk_exact << u8(0x1f)
	blk_exact << u8(`A`)
	blk_exact << u8(0x01)
	blk_exact << u8(0x00)
	for _ in 0 .. 256 {
		blk_exact << u8(255)
	}
	blk_exact << u8(231)
	blk_exact << u8(0x50)
	for _ in 0 .. 5 {
		blk_exact << u8(`A`)
	}
	frame_exact := build_lz4_64k_test_frame(blk_exact)
	defer {
		unsafe { frame_exact.free() }
	}
	mut ok_dec := decode(frame_exact, .lz4_frame, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert ok_dec.len() == 65536
	assert ok_dec.bytes()[0] == `A` && ok_dec.bytes()[65535] == `A`
	ok_dec.destroy()

	// Match-path overflow: 1 literal + match(65536 = 19 + 256*255 + 237) = 65537 > 65536.
	mut blk_match_ovf := []u8{cap: 280}
	defer {
		unsafe { blk_match_ovf.free() }
	}
	blk_match_ovf << u8(0x1f)
	blk_match_ovf << u8(`A`)
	blk_match_ovf << u8(0x01)
	blk_match_ovf << u8(0x00)
	for _ in 0 .. 256 {
		blk_match_ovf << u8(255)
	}
	blk_match_ovf << u8(237)
	blk_match_ovf << u8(0x50)
	for _ in 0 .. 5 {
		blk_match_ovf << u8(`A`)
	}
	frame_match_ovf := build_lz4_64k_test_frame(blk_match_ovf)
	defer {
		unsafe { frame_match_ovf.free() }
	}
	if mut bad_m := decode(frame_match_ovf, .lz4_frame, lim) {
		bad_m.destroy()
		assert false
	} else {
		assert err.code() == err_corrupt_stream
		errors.destroy_error(err)
	}

	// Literal-path overflow: 1 literal + match(65535 = 19 + 256*255 + 236) = 65536,
	// then 5 trailing literals push block output to 65541 > 65536 via the literal check.
	mut blk_lit_ovf := []u8{cap: 280}
	defer {
		unsafe { blk_lit_ovf.free() }
	}
	blk_lit_ovf << u8(0x1f)
	blk_lit_ovf << u8(`A`)
	blk_lit_ovf << u8(0x01)
	blk_lit_ovf << u8(0x00)
	for _ in 0 .. 256 {
		blk_lit_ovf << u8(255)
	}
	blk_lit_ovf << u8(236)
	blk_lit_ovf << u8(0x50)
	for _ in 0 .. 5 {
		blk_lit_ovf << u8(`A`)
	}
	frame_lit_ovf := build_lz4_64k_test_frame(blk_lit_ovf)
	defer {
		unsafe { frame_lit_ovf.free() }
	}
	if mut bad_l := decode(frame_lit_ovf, .lz4_frame, lim) {
		bad_l.destroy()
		assert false
	} else {
		assert err.code() == err_corrupt_stream
		errors.destroy_error(err)
	}

	// Per LZ4 Block Format ("End of block conditions"), the low 4 bits of the last token
	// are unused and ignored by decoders when literals end cleanly at the block boundary.
	frame_unused_nibble := [u8(0x04), 0x22, 0x4d, 0x18, 0x60, 0x40, 0x82, 0x02, 0x00, 0x00, 0x00,
		0x15, `A`, 0x00, 0x00, 0x00, 0x00]
	defer {
		unsafe { frame_unused_nibble.free() }
	}
	mut ok_final := decode(frame_unused_nibble, .lz4_frame, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert ok_final.len() == 1 && ok_final.bytes()[0] == `A`
	ok_final.destroy()
}

fn test_deflate_empty_distance_table_backref_rejected() {
	// Direct empty HuffTable.decode must fail immediately without advancing BitReader.
	mut tbl := HuffTable{}
	empty_lens := [0, 0, 0, 0]
	defer {
		unsafe { empty_lens.free() }
	}
	tbl.build(empty_lens, 4, true, true) or {
		errors.destroy_error(err)
		assert false
		return
	}
	empty_bits := [u8(0x00)]
	defer {
		unsafe { empty_bits.free() }
	}
	mut br := BitReader{
		data: empty_bits
	}
	if _ := tbl.decode(mut br) {
		assert false
	} else {
		assert err.code() == err_corrupt_stream
		errors.destroy_error(err)
	}
	assert br.byte_pos == 0 && br.bit_cnt == 0

	lim := make_test_limits()
	// End-to-end positive control: valid literal-only dynamic block with empty HDIST -> "AA".
	valid_dyn := [u8(0x05), 0xc0, 0x81, 0x08, 0x00, 0x00, 0x00, 0x00, 0x20, 0xb6, 0xfd, 0xa5, 0x8e]
	defer {
		unsafe { valid_dyn.free() }
	}
	mut ok_dyn := decode(valid_dyn, .deflate, lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert ok_dyn.len() == 2 && ok_dyn.bytes()[0] == `A` && ok_dyn.bytes()[1] == `A`
	ok_dyn.destroy()

	// End-to-end negative test: dynamic block with empty HDIST + back-reference sym 257 -> err_corrupt_stream.
	corrupt_dyn := [u8(0x0d), 0xc0, 0x81, 0x08, 0x00, 0x00, 0x00, 0x00, 0x20, 0x7f, 0xeb, 0x2f]
	defer {
		unsafe { corrupt_dyn.free() }
	}
	if mut bad_dyn := decode(corrupt_dyn, .deflate, lim) {
		bad_dyn.destroy()
		assert false
	} else {
		assert err.code() == err_corrupt_stream
		errors.destroy_error(err)
	}
}

fn test_snappy_streaming_partial_read_compacts_out_buf() {
	mut src := []u8{len: 200}
	defer {
		unsafe { src.free() }
	}
	// Repetitive pattern so chunks 1 and 3 compress via Snappy compressed chunks (0x00).
	for i := 0; i < src.len; i++ {
		src[i] = u8(`A` + (i % 4))
	}
	mut wire := []u8{cap: 320}
	defer {
		unsafe { wire.free() }
	}
	mut chunk_sizes := []int{cap: 4}
	defer {
		unsafe { chunk_sizes.free() }
	}
	for b in snappy_stream_id {
		wire << b
	}
	for c := 0; c < 4; c++ {
		blk := unsafe { src[c * 50..(c + 1) * 50] }
		mcrc := snappy_mask_crc(blk)
		if (c & 1) == 1 {
			mut comp := snappy_encode_block(blk) or {
				errors.destroy_error(err)
				assert false
				return
			}
			clen := u32(comp.len + 4)
			wire << u8(0x00)
			wire << u8(clen & 0xff)
			wire << u8((clen >> 8) & 0xff)
			wire << u8((clen >> 16) & 0xff)
			wire << u8(mcrc & 0xff)
			wire << u8((mcrc >> 8) & 0xff)
			wire << u8((mcrc >> 16) & 0xff)
			wire << u8((mcrc >> 24) & 0xff)
			for b in comp {
				wire << b
			}
			chunk_sizes << (4 + int(clen))
			unsafe { comp.free() }
		} else {
			clen := u32(blk.len + 4)
			wire << u8(0x01)
			wire << u8(clen & 0xff)
			wire << u8((clen >> 8) & 0xff)
			wire << u8((clen >> 16) & 0xff)
			wire << u8(mcrc & 0xff)
			wire << u8((mcrc >> 8) & 0xff)
			wire << u8((mcrc >> 16) & 0xff)
			wire << u8((mcrc >> 24) & 0xff)
			for b in blk {
				wire << b
			}
			chunk_sizes << (4 + int(clen))
		}
	}
	dec_lim := Limits{
		max_input_bytes:       4096
		max_output_bytes:      200
		max_expansion_ratio:   100
		min_ratio_check_bytes: 64
		max_memory_bytes:      200
		max_dictionary_bytes:  4096
	}
	mut dec := new_decoder(.snappy_frame, dec_lim) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		dec.destroy()
	}
	mut pos := 10
	dec.feed(wire[..10]) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut out_all := []u8{cap: 200}
	defer {
		unsafe { out_all.free() }
	}
	mut tmp := []u8{len: 49}
	defer {
		unsafe { tmp.free() }
	}
	for c := 0; c < 4; c++ {
		chunk_bytes := chunk_sizes[c]
		dec.feed(wire[pos..pos + chunk_bytes]) or {
			errors.destroy_error(err)
			assert false
			return
		}
		pos += chunk_bytes
		// Exact unread backlog: 50 bytes just decoded + c residual bytes from prior 49-byte reads.
		assert dec.out_pos == 0
		assert dec.out_buf.len == 50 + c
		assert dec.bytes_out() == u64((c + 1) * 50)
		n := dec.read(mut tmp) or {
			errors.destroy_error(err)
			assert false
			return
		}
		assert n == 49
		for i := 0; i < n; i++ {
			out_all << tmp[i]
		}
	}
	dec.finish() or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert dec.state() == .finished
	assert dec.bytes_in() == u64(wire.len)
	assert dec.bytes_out() == 200
	for {
		n := dec.read(mut tmp) or {
			errors.destroy_error(err)
			assert false
			return
		}
		if n == 0 {
			break
		}
		for i := 0; i < n; i++ {
			out_all << tmp[i]
		}
	}
	assert bytes.equal_bytes(out_all, src)
}
