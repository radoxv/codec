module compress

import base.errors
import kernels.bytes

fn laws_limits() Limits {
	return Limits{
		max_input_bytes:       1024 * 1024
		max_output_bytes:      4 * 1024 * 1024
		max_expansion_ratio:   1000
		min_ratio_check_bytes: 64
		max_memory_bytes:      8 * 1024 * 1024
		max_dictionary_bytes:  65536
	}
}

struct Prng {
mut:
	state u64
}

fn (mut p Prng) next() u64 {
	p.state += u64(0x9e3779b97f4a7c15)
	mut z := p.state
	z = (z ^ (z >> 30)) * u64(0xbf58476d1ce4e5b9)
	z = (z ^ (z >> 27)) * u64(0x94d049bb133111eb)
	return z ^ (z >> 31)
}

fn test_law_lossless_roundtrip_seeded_and_multiblock() {
	lim := laws_limits()
	algos := [Algorithm.deflate, .zlib, .gzip, .lz4_frame, .snappy_frame]!
	levels := [Level.store, .fast, .balanced]!

	// 1-byte, repetitive, pseudo-random, and >64 KiB multi-block payloads
	sizes := [1, 137, 4096, 70000]!
	mut rng := Prng{
		state: u64(0x123456789abcdef0)
	}
	for sz in sizes {
		mut payload := []u8{len: sz}
		for i := 0; i < sz; i++ {
			if i % 3 == 0 {
				payload[i] = u8(rng.next() & 0xff)
			} else {
				payload[i] = u8((i % 19) + 48)
			}
		}
		for algo in algos {
			for lvl in levels {
				mut enc := encode(payload, algo, lvl, lim) or {
					unsafe { payload.free() }
					errors.destroy_error_payload(err)
					unsafe {
						err.free()
					}
					assert false
					return
				}
				mut dec := decode(enc.bytes(), algo, lim) or {
					enc.destroy()
					unsafe { payload.free() }
					errors.destroy_error_payload(err)
					unsafe {
						err.free()
					}
					assert false
					return
				}
				assert bytes.equal_bytes(dec.bytes(), payload)
				dec.destroy()
				enc.destroy()
			}
		}
		unsafe { payload.free() }
	}
}

fn test_law_streaming_equivalence_arbitrary_chunks() {
	lim := laws_limits()
	algos := [Algorithm.deflate, .zlib, .gzip, .lz4_frame, .snappy_frame]!
	chunk_sizes := [1, 3, 7, 64, 4096]!
	mut payload := []u8{len: 2500}
	defer {
		unsafe { payload.free() }
	}
	for i := 0; i < payload.len; i++ {
		payload[i] = u8((i * 7) % 127)
	}

	for algo in algos {
		mut enc := encode(payload, algo, .balanced, lim) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		mut oneshot := decode(enc.bytes(), algo, lim) or {
			enc.destroy()
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		enc_bytes := enc.bytes()
		for csz in chunk_sizes {
			mut dec := new_decoder(algo, lim) or {
				oneshot.destroy()
				enc.destroy()
				errors.destroy_error_payload(err)
				unsafe {
					err.free()
				}
				assert false
				return
			}
			mut out := []u8{cap: payload.len}
			mut scratch := []u8{len: 64}
			mut pos := 0
			for pos < enc_bytes.len {
				end := if pos + csz < enc_bytes.len { pos + csz } else { enc_bytes.len }
				dec.feed(enc_bytes[pos..end]) or {
					unsafe { scratch.free() }
					unsafe { out.free() }
					dec.destroy()
					oneshot.destroy()
					enc.destroy()
					errors.destroy_error_payload(err)
					unsafe {
						err.free()
					}
					assert false
					return
				}
				for {
					n := dec.read(mut scratch) or {
						assert false
						return
					}
					if n == 0 {
						break
					}
					append_slice(mut out, scratch[0..n]) or {
						assert false
						return
					}
				}
				pos = end
			}
			dec.finish() or {
				unsafe { scratch.free() }
				unsafe { out.free() }
				dec.destroy()
				oneshot.destroy()
				enc.destroy()
				errors.destroy_error_payload(err)
				unsafe {
					err.free()
				}
				assert false
				return
			}
			for {
				n := dec.read(mut scratch) or {
					assert false
					return
				}
				if n == 0 {
					break
				}
				append_slice(mut out, scratch[0..n]) or {
					assert false
					return
				}
			}
			assert bytes.equal_bytes(out, oneshot.bytes())
			unsafe { scratch.free() }
			unsafe { out.free() }
			dec.destroy()
		}
		oneshot.destroy()
		enc.destroy()
	}
}

fn test_law_xxh32_and_limits_incremental() {
	empty := []u8{}
	assert xxh32(empty, 0) == u32(0x02cc5d05)

	lim := Limits{
		max_input_bytes:       1024
		max_output_bytes:      256
		max_expansion_ratio:   4
		min_ratio_check_bytes: 32
		max_memory_bytes:      1024
		max_dictionary_bytes:  1024
	}
	if _ := lim.check(0, 1) {
		assert false
	} else {
		assert err.code() == err_corrupt_stream
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	if _ := lim.check(4, 32) {
		assert false
	} else {
		assert err.code() == err_ratio_exceeded
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	if _ := lim.check(100, 257) {
		assert false
	} else {
		assert err.code() == err_output_too_large
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	lim.check(10, 32) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
	}
}

fn test_law_dictionary_id_isolation() {
	lim := laws_limits()
	sa := 'alpha_bravo_charlie_delta_echo_foxtrot_golf_hotel'.bytes()
	sb := '11111_22222_33333_44444_55555_66666_77777_88888'.bytes()
	defer {
		unsafe {
			sa.free()
			sb.free()
		}
	}
	arr_a := [sa]
	arr_b := [sb]
	defer {
		unsafe {
			arr_a.free()
			arr_b.free()
		}
	}
	mut da := train_dictionary(arr_a, 64, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		da.destroy()
	}
	mut db := train_dictionary(arr_b, 64, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		db.destroy()
	}
	assert da.id() != db.id()

	mut enc := encode_with_dictionary(sa, &da, .fast, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	defer {
		enc.destroy()
	}

	mut ok_dec := decode_with_dictionary(enc.bytes(), &da, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert bytes.equal_bytes(ok_dec.bytes(), sa)
	ok_dec.destroy()

	if mut bad := decode_with_dictionary(enc.bytes(), &db, lim) {
		bad.destroy()
		assert false
	} else {
		assert err.code() == err_dictionary_mismatch
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
	if mut no_dict := decode(enc.bytes(), .lz4_frame, lim) {
		no_dict.destroy()
		assert false
	} else {
		assert err.code() == err_dictionary_mismatch
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}
