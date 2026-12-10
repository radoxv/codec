module schema

import base.errors

const sha256_k = [
	u32(0x428a2f98),
	0x71374491,
	0xb5c0fbcf,
	0xe9b5dba5,
	0x3956c25b,
	0x59f111f1,
	0x923f82a4,
	0xab1c5ed5,
	0xd807aa98,
	0x12835b01,
	0x243185be,
	0x550c7dc3,
	0x72be5d74,
	0x80deb1fe,
	0x9bdc06a7,
	0xc19bf174,
	0xe49b69c1,
	0xefbe4786,
	0x0fc19dc6,
	0x240ca1cc,
	0x2de92c6f,
	0x4a7484aa,
	0x5cb0a9dc,
	0x76f988da,
	0x983e5152,
	0xa831c66d,
	0xb00327c8,
	0xbf597fc7,
	0xc6e00bf3,
	0xd5a79147,
	0x06ca6351,
	0x14292967,
	0x27b70a85,
	0x2e1b2138,
	0x4d2c6dfc,
	0x53380d13,
	0x650a7354,
	0x766a0abb,
	0x81c2c92e,
	0x92722c85,
	0xa2bfe8a1,
	0xa81a664b,
	0xc24b8b70,
	0xc76c51a3,
	0xd192e819,
	0xd6990624,
	0xf40e3585,
	0x106aa070,
	0x19a4c116,
	0x1e376c08,
	0x2748774c,
	0x34b0bcb5,
	0x391c0cb3,
	0x4ed8aa4a,
	0x5b9cca4f,
	0x682e6ff3,
	0x748f82ee,
	0x78a5636f,
	0x84c87814,
	0x8cc70208,
	0x90befffa,
	0xa4506ceb,
	0xbef9a3f7,
	0xc67178f2,
]!

const fingerprint_domain = 'radoxv.codec.schema.v1\x00'
const hex_digits = '0123456789abcdef'

struct Sha256 {
mut:
	state      [8]u32
	buf        [64]u8
	buf_len    int
	total_bits u64
}

fn new_sha256() Sha256 {
	return Sha256{
		state: [
			u32(0x6a09e667),
			0xbb67ae85,
			0x3c6ef372,
			0xa54ff53a,
			0x510e527f,
			0x9b05688c,
			0x1f83d9ab,
			0x5be0cd19,
		]!
	}
}

@[inline]
fn rotr32(x u32, n u32) u32 {
	return (x >> n) | (x << (u32(32) - n))
}

fn (mut s Sha256) compress_block() {
	mut w := [64]u32{}
	for i := 0; i < 16; i++ {
		j := i * 4
		w[i] = (u32(s.buf[j]) << 24) | (u32(s.buf[j + 1]) << 16) | (u32(s.buf[j + 2]) << 8) | u32(s.buf[j + 3])
	}
	for i := 16; i < 64; i++ {
		s0 := rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3)
		s1 := rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10)
		w[i] = w[i - 16] + s0 + w[i - 7] + s1
	}
	mut a := s.state[0]
	mut b := s.state[1]
	mut c := s.state[2]
	mut d := s.state[3]
	mut e := s.state[4]
	mut f := s.state[5]
	mut g := s.state[6]
	mut h := s.state[7]
	for i := 0; i < 64; i++ {
		s1 := rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25)
		ch := (e & f) ^ ((~e) & g)
		temp1 := h + s1 + ch + sha256_k[i] + w[i]
		s0 := rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22)
		maj := (a & b) ^ (a & c) ^ (b & c)
		temp2 := s0 + maj
		h = g
		g = f
		f = e
		e = d + temp1
		d = c
		c = b
		b = a
		a = temp1 + temp2
	}
	s.state[0] += a
	s.state[1] += b
	s.state[2] += c
	s.state[3] += d
	s.state[4] += e
	s.state[5] += f
	s.state[6] += g
	s.state[7] += h
}

@[inline]
fn (mut s Sha256) update_u8(v u8) {
	s.buf[s.buf_len] = v
	s.buf_len++
	s.total_bits += 8
	if s.buf_len == 64 {
		s.compress_block()
		s.buf_len = 0
	}
}

fn (mut s Sha256) update_str(str string) {
	for i := 0; i < str.len; i++ {
		s.update_u8(str[i])
	}
}

fn (mut s Sha256) update_u32_be(v u32) {
	s.update_u8(u8(v >> 24))
	s.update_u8(u8(v >> 16))
	s.update_u8(u8(v >> 8))
	s.update_u8(u8(v))
}

fn (mut s Sha256) update_u64_be(v u64) {
	s.update_u8(u8(v >> 56))
	s.update_u8(u8(v >> 48))
	s.update_u8(u8(v >> 40))
	s.update_u8(u8(v >> 32))
	s.update_u8(u8(v >> 24))
	s.update_u8(u8(v >> 16))
	s.update_u8(u8(v >> 8))
	s.update_u8(u8(v))
}

fn (mut s Sha256) finish() [32]u8 {
	bit_len := s.total_bits
	s.update_u8(0x80)
	for s.buf_len != 56 {
		s.update_u8(0)
	}
	s.update_u64_be(bit_len)
	mut out := [32]u8{}
	for i := 0; i < 8; i++ {
		w := s.state[i]
		out[i * 4] = u8(w >> 24)
		out[i * 4 + 1] = u8(w >> 16)
		out[i * 4 + 2] = u8(w >> 8)
		out[i * 4 + 3] = u8(w)
	}
	return out
}

fn canonical_default_bits(d ScalarDefault) u64 {
	return match d.kind {
		.none_default {
			u64(0)
		}
		.bool_val {
			if d.bool_v {
				u64(1)
			} else {
				u64(0)
			}
		}
		.i64_val {
			u64(d.i64_v)
		}
		.u64_val {
			d.u64_v
		}
		.f64_val {
			bits := f64_bits(d.f64_v)
			if bits == u64(0x8000000000000000) {
				u64(0)
			} else {
				bits
			}
		}
	}
}

// fingerprint computes the normative order-independent FIPS 180-4 SHA-256 digest with 0 heap allocations.
pub fn (s &Schema) fingerprint() ![32]u8 {
	if !s.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized schema')
	}
	mut h := new_sha256()
	h.update_str(fingerprint_domain)
	h.update_u32_be(u32(s.schema_name.len))
	h.update_str(s.schema_name)
	h.update_u32_be(s.ver.major)
	h.update_u32_be(s.ver.minor)
	h.update_u32_be(s.ver.patch)
	h.update_u32_be(u32(s.fields.len))
	for f in s.fields {
		h.update_u32_be(f.id)
		h.update_u32_be(u32(f.name.len))
		h.update_str(f.name)
		h.update_u8(u8(f.kind))
		h.update_u8(u8(f.requirement))
		h.update_u64_be(f.max_bytes)
		h.update_u8(u8(f.default_val.kind))
		if f.default_val.kind != .none_default {
			h.update_u64_be(canonical_default_bits(f.default_val))
		}
	}
	return h.finish()
}

// fingerprint_u64 returns the first 8 bytes of fingerprint() as a little-endian u64.
pub fn (s &Schema) fingerprint_u64() !u64 {
	digest := s.fingerprint()!
	return u64(digest[0]) | (u64(digest[1]) << 8) | (u64(digest[2]) << 16) | (u64(digest[3]) << 24) | (u64(digest[4]) << 32) | (u64(digest[5]) << 40) | (u64(digest[6]) << 48) | (u64(digest[7]) << 56)
}

// fingerprint_hex_into writes the 64-byte lowercase hex fingerprint into dst with 0 heap allocations.
pub fn (s &Schema) fingerprint_hex_into(mut dst []u8) !int {
	if !s.initialized {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized schema')
	}
	if dst.len < 64 {
		return errors.new_literal(err_out_of_bounds, .invalid_input, 'destination buffer must be at least 64 bytes')
	}
	digest := s.fingerprint()!
	for i := 0; i < 32; i++ {
		b := digest[i]
		dst[i * 2] = hex_digits[b >> 4]
		dst[i * 2 + 1] = hex_digits[b & 0x0f]
	}
	return 64
}

// fingerprint_hex returns an owned 64-character lowercase hex fingerprint string.
pub fn (s &Schema) fingerprint_hex() !string {
	digest := s.fingerprint()!
	mut raw := unsafe { malloc_noscan(65) }
	for i := 0; i < 32; i++ {
		b := digest[i]
		unsafe {
			raw[i * 2] = hex_digits[b >> 4]
			raw[i * 2 + 1] = hex_digits[b & 0x0f]
		}
	}
	unsafe {
		raw[64] = 0
		return tos(raw, 64)
	}
}
