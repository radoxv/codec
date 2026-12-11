module codec

import base.errors

struct SplitMix64 {
mut:
	state u64
}

fn (mut rng SplitMix64) next_u64() u64 {
	rng.state += u64(0x9e3779b97f4a7c15)
	mut z := rng.state
	z = (z ^ (z >> 30)) * u64(0xbf58476d1ce4e5b9)
	z = (z ^ (z >> 27)) * u64(0x94d049bb133111eb)
	return z ^ (z >> 31)
}

fn laws_limits() Limits {
	return Limits{
		max_frame_bytes:   8192
		max_nesting_depth: 16
		max_elements:      256
		max_string_bytes:  2048
	}
}

fn test_endian_roundtrip_law() {
	lim := laws_limits()
	mut rng := SplitMix64{
		state: u64(0x123456789abcdef0)
	}
	mut buf := []u8{len: 8}
	defer {
		unsafe { buf.free() }
	}
	for _ in 0 .. 200 {
		val := rng.next_u64()
		// Little endian vs independent shift oracle
		mut wl := new_writer_into(mut buf, .little, lim) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		wl.write_u64(val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		for i in 0 .. 8 {
			assert buf[i] == u8((val >> (i * 8)) & 0xff)
		}
		mut rl := new_reader(buf, .little, lim) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		got_l := rl.read_u64() or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert got_l == val

		// Big endian vs independent shift oracle
		mut wb := new_writer_into(mut buf, .big, lim) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		wb.write_u64(val) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		for i in 0 .. 8 {
			assert buf[i] == u8((val >> ((7 - i) * 8)) & 0xff)
		}
		mut rb := new_reader(buf, .big, lim) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		got_b := rb.read_u64() or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert got_b == val
	}
}

fn test_varint_and_zigzag_bijection_law() {
	mut rng := SplitMix64{
		state: u64(0xfedcba9876543210)
	}
	mut buf := []u8{len: max_varint_bytes}
	defer {
		unsafe { buf.free() }
	}
	edge_u := [u64(0), 1, 127, 128, 16383, 16384, u64(max_u32), max_u64]
	defer {
		unsafe { edge_u.free() }
	}
	for u in edge_u {
		n := encode_uvarint_into(u, mut buf) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert n >= 1 && n <= max_varint_bytes
		dec, used := decode_uvarint(buf[..n]) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert dec == u && used == n
	}
	edge_s := [i64(0), -1, 1, -64, 63, -65, 64, min_i64, max_i64]
	defer {
		unsafe { edge_s.free() }
	}
	for s in edge_s {
		n := encode_svarint_into(s, mut buf) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		dec, used := decode_svarint(buf[..n]) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert dec == s && used == n
	}
	for _ in 0 .. 500 {
		mask_shift := int(rng.next_u64() % 64)
		raw := rng.next_u64() >> mask_shift
		nu := encode_uvarint_into(raw, mut buf) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		du, uu := decode_uvarint(buf[..nu]) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert du == raw && uu == nu

		sval := i64(rng.next_u64())
		ns := encode_svarint_into(sval, mut buf) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		ds, us := decode_svarint(buf[..ns]) or {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
			assert false
			return
		}
		assert ds == sval && us == ns
	}
}

fn test_frame_integrity_tamper_and_truncation_law() {
	lim := laws_limits()
	mut rng := SplitMix64{
		state: u64(0x0102030405060708)
	}
	mut payload := []u8{len: 37}
	defer {
		unsafe { payload.free() }
	}
	for i in 0 .. payload.len {
		payload[i] = u8(rng.next_u64() & 0xff)
	}
	mut frame := []u8{len: frame_header_bytes + payload.len + frame_checksum_bytes}
	defer {
		unsafe { frame.free() }
	}
	total := encode_frame_into(mut frame, payload, .crc32c, lim) or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
		assert false
		return
	}
	assert total == frame.len

	// Single-bit flip at every byte position must fail
	for byte_idx in 0 .. total {
		bit_mask := u8(1) << (byte_idx % 8)
		frame[byte_idx] ^= bit_mask
		if _, _ := decode_frame(frame, .crc32c, lim) {
			assert false
		} else {
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
		}
		frame[byte_idx] ^= bit_mask
	}

	// Truncation at every prefix length 0..total-1 must fail with err_unexpected_eof
	for prefix_len in 0 .. total {
		if _, _ := decode_frame(frame[..prefix_len], .crc32c, lim) {
			assert false
		} else {
			assert err.code() == err_unexpected_eof
			errors.destroy_error_payload(err)
			unsafe {
				err.free()
			}
		}
	}
}
