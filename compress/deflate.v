module compress

import base.errors

const crc32_ieee_table = [
	u32(0x00000000),
	0x77073096,
	0xee0e612c,
	0x990951ba,
	0x076dc419,
	0x706af48f,
	0xe963a535,
	0x9e6495a3,
	0x0edb8832,
	0x79dcb8a4,
	0xe0d5e91e,
	0x97d2d988,
	0x09b64c2b,
	0x7eb17cbd,
	0xe7b82d07,
	0x90bf1d91,
	0x1db71064,
	0x6ab020f2,
	0xf3b97148,
	0x84be41de,
	0x1adad47d,
	0x6ddde4eb,
	0xf4d4b551,
	0x83d385c7,
	0x136c9856,
	0x646ba8c0,
	0xfd62f97a,
	0x8a65c9ec,
	0x14015c4f,
	0x63066cd9,
	0xfa0f3d63,
	0x8d080df5,
	0x3b6e20c8,
	0x4c69105e,
	0xd56041e4,
	0xa2677172,
	0x3c03e4d1,
	0x4b04d447,
	0xd20d85fd,
	0xa50ab56b,
	0x35b5a8fa,
	0x42b2986c,
	0xdbbbc9d6,
	0xacbcf940,
	0x32d86ce3,
	0x45df5c75,
	0xdcd60dcf,
	0xabd13d59,
	0x26d930ac,
	0x51de003a,
	0xc8d75180,
	0xbfd06116,
	0x21b4f4b5,
	0x56b3c423,
	0xcfba9599,
	0xb8bda50f,
	0x2802b89e,
	0x5f058808,
	0xc60cd9b2,
	0xb10be924,
	0x2f6f7c87,
	0x58684c11,
	0xc1611dab,
	0xb6662d3d,
	0x76dc4190,
	0x01db7106,
	0x98d220bc,
	0xefd5102a,
	0x71b18589,
	0x06b6b51f,
	0x9fbfe4a5,
	0xe8b8d433,
	0x7807c9a2,
	0x0f00f934,
	0x9609a88e,
	0xe10e9818,
	0x7f6a0dbb,
	0x086d3d2d,
	0x91646c97,
	0xe6635c01,
	0x6b6b51f4,
	0x1c6c6162,
	0x856530d8,
	0xf262004e,
	0x6c0695ed,
	0x1b01a57b,
	0x8208f4c1,
	0xf50fc457,
	0x65b0d9c6,
	0x12b7e950,
	0x8bbeb8ea,
	0xfcb9887c,
	0x62dd1ddf,
	0x15da2d49,
	0x8cd37cf3,
	0xfbd44c65,
	0x4db26158,
	0x3ab551ce,
	0xa3bc0074,
	0xd4bb30e2,
	0x4adfa541,
	0x3dd895d7,
	0xa4d1c46d,
	0xd3d6f4fb,
	0x4369e96a,
	0x346ed9fc,
	0xad678846,
	0xda60b8d0,
	0x44042d73,
	0x33031de5,
	0xaa0a4c5f,
	0xdd0d7cc9,
	0x5005713c,
	0x270241aa,
	0xbe0b1010,
	0xc90c2086,
	0x5768b525,
	0x206f85b3,
	0xb966d409,
	0xce61e49f,
	0x5edef90e,
	0x29d9c998,
	0xb0d09822,
	0xc7d7a8b4,
	0x59b33d17,
	0x2eb40d81,
	0xb7bd5c3b,
	0xc0ba6cad,
	0xedb88320,
	0x9abfb3b6,
	0x03b6e20c,
	0x74b1d29a,
	0xead54739,
	0x9dd277af,
	0x04db2615,
	0x73dc1683,
	0xe3630b12,
	0x94643b84,
	0x0d6d6a3e,
	0x7a6a5aa8,
	0xe40ecf0b,
	0x9309ff9d,
	0x0a00ae27,
	0x7d079eb1,
	0xf00f9344,
	0x8708a3d2,
	0x1e01f268,
	0x6906c2fe,
	0xf762575d,
	0x806567cb,
	0x196c3671,
	0x6e6b06e7,
	0xfed41b76,
	0x89d32be0,
	0x10da7a5a,
	0x67dd4acc,
	0xf9b9df6f,
	0x8ebeeff9,
	0x17b7be43,
	0x60b08ed5,
	0xd6d6a3e8,
	0xa1d1937e,
	0x38d8c2c4,
	0x4fdff252,
	0xd1bb67f1,
	0xa6bc5767,
	0x3fb506dd,
	0x48b2364b,
	0xd80d2bda,
	0xaf0a1b4c,
	0x36034af6,
	0x41047a60,
	0xdf60efc3,
	0xa867df55,
	0x316e8eef,
	0x4669be79,
	0xcb61b38c,
	0xbc66831a,
	0x256fd2a0,
	0x5268e236,
	0xcc0c7795,
	0xbb0b4703,
	0x220216b9,
	0x5505262f,
	0xc5ba3bbe,
	0xb2bd0b28,
	0x2bb45a92,
	0x5cb36a04,
	0xc2d7ffa7,
	0xb5d0cf31,
	0x2cd99e8b,
	0x5bdeae1d,
	0x9b64c2b0,
	0xec63f226,
	0x756aa39c,
	0x026d930a,
	0x9c0906a9,
	0xeb0e363f,
	0x72076785,
	0x05005713,
	0x95bf4a82,
	0xe2b87a14,
	0x7bb12bae,
	0x0cb61b38,
	0x92d28e9b,
	0xe5d5be0d,
	0x7cdcefb7,
	0x0bdbdf21,
	0x86d3d2d4,
	0xf1d4e242,
	0x68ddb3f8,
	0x1fda836e,
	0x81be16cd,
	0xf6b9265b,
	0x6fb077e1,
	0x18b74777,
	0x88085ae6,
	0xff0f6a70,
	0x66063bca,
	0x11010b5c,
	0x8f659eff,
	0xf862ae69,
	0x616bffd3,
	0x166ccf45,
	0xa00ae278,
	0xd70dd2ee,
	0x4e048354,
	0x3903b3c2,
	0xa7672661,
	0xd06016f7,
	0x4969474d,
	0x3e6e77db,
	0xaed16a4a,
	0xd9d65adc,
	0x40df0b66,
	0x37d83bf0,
	0xa9bcae53,
	0xdebb9ec5,
	0x47b2cf7f,
	0x30b5ffe9,
	0xbdbdf21c,
	0xcabac28a,
	0x53b39330,
	0x24b4a3a6,
	0xbad03605,
	0xcdd70693,
	0x54de5729,
	0x23d967bf,
	0xb3667a2e,
	0xc4614ab8,
	0x5d681b02,
	0x2a6f2b94,
	0xb40bbe37,
	0xc30c8ea1,
	0x5a05df1b,
	0x2d02ef8d,
]!

const deflate_cl_order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]!

const deflate_len_base = [
	3,
	4,
	5,
	6,
	7,
	8,
	9,
	10,
	11,
	13,
	15,
	17,
	19,
	23,
	27,
	31,
	35,
	43,
	51,
	59,
	67,
	83,
	99,
	115,
	131,
	163,
	195,
	227,
	258,
]!

const deflate_len_extra = [
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	0,
	1,
	1,
	1,
	1,
	2,
	2,
	2,
	2,
	3,
	3,
	3,
	3,
	4,
	4,
	4,
	4,
	5,
	5,
	5,
	5,
	0,
]!

const deflate_dist_base = [
	1,
	2,
	3,
	4,
	5,
	7,
	9,
	13,
	17,
	25,
	33,
	49,
	65,
	97,
	129,
	193,
	257,
	385,
	513,
	769,
	1025,
	1537,
	2049,
	3073,
	4097,
	6145,
	8193,
	12289,
	16385,
	24577,
]!

const deflate_dist_extra = [
	0,
	0,
	0,
	0,
	1,
	1,
	2,
	2,
	3,
	3,
	4,
	4,
	5,
	5,
	6,
	6,
	7,
	7,
	8,
	8,
	9,
	9,
	10,
	10,
	11,
	11,
	12,
	12,
	13,
	13,
]!

fn adler32(data []u8) u32 {
	mut s1 := u32(1)
	mut s2 := u32(0)
	for b in data {
		s1 = (s1 + u32(b)) % u32(65521)
		s2 = (s2 + s1) % u32(65521)
	}
	return (s2 << 16) | s1
}

fn crc32_ieee(data []u8) u32 {
	mut crc := u32(0xffffffff)
	for b in data {
		crc = crc32_ieee_table[(crc ^ u32(b)) & u32(0xff)] ^ (crc >> 8)
	}
	return crc ^ u32(0xffffffff)
}

fn grow_buf_budgeted(mut buf []u8, extra int, mut bt BudgetTracker) ! {
	if extra <= 0 {
		return
	}
	if buf.len > max_int - extra {
		return errors.new_literal(err_output_too_large, .limit_exceeded, 'buffer size overflow')
	}
	needed := buf.len + extra
	if needed <= buf.cap {
		return
	}
	mut new_cap := if buf.cap > 0 { buf.cap } else { 64 }
	for new_cap < needed {
		if new_cap > max_int / 2 {
			new_cap = needed
			break
		}
		new_cap *= 2
	}
	if u64(new_cap) > bt.max_memory_bytes {
		if u64(needed) <= bt.max_memory_bytes {
			new_cap = int(bt.max_memory_bytes)
		} else {
			return errors.new_literal(err_memory_limit_exceeded, .limit_exceeded, 'peak memory exceeds max_memory_bytes')
		}
	}
	bt.reserve(u64(new_cap))!
	mut next := []u8{len: buf.len, cap: new_cap}
	if buf.len > 0 {
		unsafe {
			vmemcpy(next.data, buf.data, buf.len)
		}
	}
	unsafe {
		buf.free()
		buf = next
	}
}

fn append_byte_budgeted(mut buf []u8, b u8, mut bt BudgetTracker) ! {
	grow_buf_budgeted(mut buf, 1, mut bt)!
	buf << b
}

fn append_slice_budgeted(mut buf []u8, src []u8, mut bt BudgetTracker) ! {
	if src.len == 0 {
		return
	}
	grow_buf_budgeted(mut buf, src.len, mut bt)!
	old_len := buf.len
	unsafe {
		vmemcpy(&u8(buf.data) + old_len, src.data, src.len)
		buf.len = old_len + src.len
	}
}

fn grow_buf(mut buf []u8, extra int) ! {
	if extra <= 0 {
		return
	}
	if buf.len > max_int - extra {
		return errors.new_literal(err_output_too_large, .limit_exceeded, 'buffer size overflow')
	}
	needed := buf.len + extra
	if needed <= buf.cap {
		return
	}
	mut new_cap := if buf.cap > 0 { buf.cap } else { 64 }
	for new_cap < needed {
		if new_cap > max_int / 2 {
			new_cap = needed
			break
		}
		new_cap *= 2
	}
	mut next := []u8{len: buf.len, cap: new_cap}
	if buf.len > 0 {
		unsafe {
			vmemcpy(next.data, buf.data, buf.len)
		}
	}
	unsafe {
		buf.free()
		buf = next
	}
}

fn append_byte(mut buf []u8, b u8) ! {
	grow_buf(mut buf, 1)!
	buf << b
}

fn append_slice(mut buf []u8, src []u8) ! {
	if src.len == 0 {
		return
	}
	grow_buf(mut buf, src.len)!
	old_len := buf.len
	unsafe {
		vmemcpy(&u8(buf.data) + old_len, src.data, src.len)
		buf.len = old_len + src.len
	}
}

struct BitReader {
	data []u8
mut:
	byte_pos int
	bit_buf  u64
	bit_cnt  int
}

fn (mut br BitReader) ensure_bits(n int) ! {
	for br.bit_cnt < n {
		if br.byte_pos >= br.data.len {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected end of compressed stream')
		}
		br.bit_buf |= u64(br.data[br.byte_pos]) << u64(br.bit_cnt)
		br.byte_pos++
		br.bit_cnt += 8
	}
}

fn (mut br BitReader) read_bits(n int) !u32 {
	if n == 0 {
		return u32(0)
	}
	br.ensure_bits(n)!
	val := u32(br.bit_buf & ((u64(1) << u64(n)) - 1))
	br.bit_buf >>= u64(n)
	br.bit_cnt -= n
	return val
}

fn (mut br BitReader) read_bit() !u32 {
	if br.bit_cnt == 0 {
		br.ensure_bits(1)!
	}
	val := u32(br.bit_buf & 1)
	br.bit_buf >>= 1
	br.bit_cnt--
	return val
}

fn (mut br BitReader) align_to_byte() {
	discard := br.bit_cnt & 7
	if discard > 0 {
		br.bit_buf >>= u64(discard)
		br.bit_cnt -= discard
	}
	if br.bit_cnt >= 8 {
		back := br.bit_cnt / 8
		br.byte_pos -= back
		br.bit_buf = 0
		br.bit_cnt = 0
	}
}

struct HuffTable {
mut:
	counts  [16]int
	symbols [288]u16
}

fn (mut tbl HuffTable) build(lengths []int, num_syms int, allow_empty bool, allow_single bool) ! {
	for i := 0; i < 16; i++ {
		tbl.counts[i] = 0
	}
	for i := 0; i < num_syms; i++ {
		l := lengths[i]
		if l < 0 || l > 15 {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid huffman code length')
		}
		tbl.counts[l]++
	}
	if tbl.counts[0] == num_syms {
		if allow_empty {
			return
		}
		return errors.new_literal(err_corrupt_stream, .corrupt, 'empty huffman table')
	}
	mut left := 1
	for bits := 1; bits <= 15; bits++ {
		left <<= 1
		left -= tbl.counts[bits]
		if left < 0 {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'oversubscribed huffman table')
		}
	}
	num_used := num_syms - tbl.counts[0]
	if left > 0 && !(allow_single && num_used == 1 && tbl.counts[1] == 1) {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'incomplete huffman table')
	}
	mut offs := [16]int{}
	for bits := 1; bits < 15; bits++ {
		offs[bits + 1] = offs[bits] + tbl.counts[bits]
	}
	for sym := 0; sym < num_syms; sym++ {
		l := lengths[sym]
		if l != 0 {
			idx := offs[l]
			offs[l]++
			tbl.symbols[idx] = u16(sym)
		}
	}
}

fn (tbl &HuffTable) decode(mut br BitReader) !int {
	mut code := 0
	mut first := 0
	mut index := 0
	for len := 1; len <= 15; len++ {
		b := int(br.read_bit()!)
		code |= b
		count := tbl.counts[len]
		if code - count < first {
			return int(tbl.symbols[index + (code - first)])
		}
		index += count
		first += count
		first <<= 1
		code <<= 1
	}
	return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid huffman symbol')
}

fn build_fixed_tables(mut litlen HuffTable, mut dist HuffTable) ! {
	mut ll := []int{len: 288}
	defer {
		unsafe { ll.free() }
	}
	for i := 0; i < 144; i++ {
		ll[i] = 8
	}
	for i := 144; i < 256; i++ {
		ll[i] = 9
	}
	for i := 256; i < 280; i++ {
		ll[i] = 7
	}
	for i := 280; i < 288; i++ {
		ll[i] = 8
	}
	litlen.build(ll, 288, false, false)!
	mut dl := []int{len: 32}
	defer {
		unsafe { dl.free() }
	}
	for i := 0; i < 32; i++ {
		dl[i] = 5
	}
	dist.build(dl, 32, false, false)!
}

fn decode_dynamic_tables(mut br BitReader, mut litlen HuffTable, mut dist HuffTable) ! {
	hlit := int(br.read_bits(5)!) + 257
	hdist := int(br.read_bits(5)!) + 1
	hclen := int(br.read_bits(4)!) + 4
	if hlit > 286 || hdist > 30 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid dynamic huffman header counts')
	}
	mut cl_lens := []int{len: 19}
	defer {
		unsafe { cl_lens.free() }
	}
	for i := 0; i < hclen; i++ {
		cl_lens[deflate_cl_order[i]] = int(br.read_bits(3)!)
	}
	mut cl_tbl := HuffTable{}
	cl_tbl.build(cl_lens, 19, false, true)!

	total := hlit + hdist
	mut lengths := []int{len: total}
	defer {
		unsafe { lengths.free() }
	}
	mut idx := 0
	for idx < total {
		sym := cl_tbl.decode(mut br)!
		if sym < 16 {
			lengths[idx] = sym
			idx++
		} else {
			mut rep := 0
			mut val := 0
			if sym == 16 {
				if idx == 0 {
					return errors.new_literal(err_corrupt_stream, .corrupt, 'repeat code at start of huffman lengths')
				}
				val = lengths[idx - 1]
				rep = int(br.read_bits(2)!) + 3
			} else if sym == 17 {
				rep = int(br.read_bits(3)!) + 3
			} else {
				rep = int(br.read_bits(7)!) + 11
			}
			if idx + rep > total {
				return errors.new_literal(err_corrupt_stream, .corrupt, 'huffman code lengths overflow')
			}
			for r := 0; r < rep; r++ {
				lengths[idx] = val
				idx++
			}
		}
	}
	if lengths[256] == 0 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'missing end-of-block symbol in dynamic huffman table')
	}
	litlen.build(lengths[0..hlit], hlit, false, true)!
	dist.build(lengths[hlit..total], hdist, true, true)!
}

fn inflate_raw(input []u8, base_consumed u64, limits Limits, mut bt BudgetTracker) !([]u8, int) {
	mut br := BitReader{
		data: input
	}
	init_cap := if limits.max_memory_bytes < 64 { int(limits.max_memory_bytes) } else { 64 }
	bt.reserve(u64(init_cap))!
	mut out := []u8{cap: init_cap}
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	mut litlen := HuffTable{}
	mut dist_tbl := HuffTable{}
	for {
		bfinal := br.read_bit()!
		btype := br.read_bits(2)!
		if btype == 0 {
			br.align_to_byte()
			if br.byte_pos + 4 > br.data.len {
				return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated stored block header')
			}
			blk_len := int(u16(br.data[br.byte_pos]) | (u16(br.data[br.byte_pos + 1]) << 8))
			blk_nlen := int(u16(br.data[br.byte_pos + 2]) | (u16(br.data[br.byte_pos + 3]) << 8))
			if (blk_len ^ 0xffff) != blk_nlen {
				return errors.new_literal(err_corrupt_stream, .corrupt, 'corrupt stored block length complement')
			}
			br.byte_pos += 4
			if br.byte_pos + blk_len > br.data.len {
				return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated stored block payload')
			}
			limits.check(base_consumed + u64(br.byte_pos + blk_len), u64(out.len) + u64(blk_len))!
			append_slice_budgeted(mut out, br.data[br.byte_pos..br.byte_pos + blk_len], mut bt)!
			br.byte_pos += blk_len
		} else if btype == 1 || btype == 2 {
			if btype == 1 {
				build_fixed_tables(mut litlen, mut dist_tbl)!
			} else {
				decode_dynamic_tables(mut br, mut litlen, mut dist_tbl)!
			}
			for {
				sym := litlen.decode(mut br)!
				if sym < 256 {
					limits.check(base_consumed + u64(br.byte_pos), u64(out.len) + 1)!
					append_byte_budgeted(mut out, u8(sym), mut bt)!
				} else if sym == 256 {
					break
				} else {
					if sym > 285 {
						return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid deflate length symbol')
					}
					lidx := sym - 257
					match_len := deflate_len_base[lidx] + int(br.read_bits(deflate_len_extra[lidx])!)
					dsym := dist_tbl.decode(mut br)!
					if dsym >= 30 {
						return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid deflate distance symbol')
					}
					dist := deflate_dist_base[dsym] + int(br.read_bits(deflate_dist_extra[dsym])!)
					if dist <= 0 || dist > out.len || dist > 32768 {
						return errors.new_literal(err_corrupt_stream, .corrupt, 'deflate distance out of range')
					}
					limits.check(base_consumed + u64(br.byte_pos), u64(out.len) + u64(match_len))!
					grow_buf_budgeted(mut out, match_len, mut bt)!
					for m := 0; m < match_len; m++ {
						out << out[out.len - dist]
					}
				}
			}
		} else {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'reserved deflate block type')
		}
		if bfinal == 1 {
			break
		}
	}
	br.align_to_byte()
	ok = true
	return out, br.byte_pos
}

fn inflate_deflate(input []u8, limits Limits, mut bt BudgetTracker) ![]u8 {
	mut out, consumed := inflate_raw(input, 0, limits, mut bt)!
	if consumed != input.len {
		unsafe { out.free() }
		return errors.new_literal(err_corrupt_stream, .corrupt, 'trailing bytes after deflate stream')
	}
	return out
}

fn inflate_zlib(input []u8, limits Limits, mut bt BudgetTracker) ![]u8 {
	if input.len < 6 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated zlib stream')
	}
	cmf := input[0]
	flg := input[1]
	if (cmf & 0x0f) != 8 || (cmf >> 4) > 7 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid zlib compression method or window')
	}
	if ((u16(cmf) << 8) | u16(flg)) % 31 != 0 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid zlib header checksum')
	}
	if (flg & 0x20) != 0 {
		return errors.new_literal(err_unsupported, .unsupported, 'zlib preset dictionary not supported')
	}
	mut out, consumed := inflate_raw(input[2..], 2, limits, mut bt)!
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	pos := 2 + consumed
	if pos + 4 > input.len {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated zlib adler32 trailer')
	}
	if pos + 4 < input.len {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'trailing bytes after zlib stream')
	}
	expected_adler := (u32(input[pos]) << 24) | (u32(input[pos + 1]) << 16) | (u32(input[pos + 2]) << 8) | u32(input[pos + 3])
	actual_adler := adler32(out)
	if actual_adler != expected_adler {
		return errors.new_literal(err_corrupt_checksum, .corrupt, 'zlib adler32 checksum mismatch')
	}
	ok = true
	return out
}

fn inflate_gzip(input []u8, limits Limits, mut bt BudgetTracker) ![]u8 {
	if input.len < 18 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated gzip stream')
	}
	if input[0] != 0x1f || input[1] != 0x8b || input[2] != 0x08 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid gzip header')
	}
	flg := input[3]
	if (flg & 0xe0) != 0 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid gzip header flags')
	}
	mut pos := 10
	if (flg & 0x04) != 0 {
		if pos + 2 > input.len {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated gzip FEXTRA')
		}
		xlen := int(u16(input[pos]) | (u16(input[pos + 1]) << 8))
		pos += 2
		if pos + xlen > input.len {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated gzip FEXTRA payload')
		}
		pos += xlen
	}
	if (flg & 0x08) != 0 {
		for pos < input.len && input[pos] != 0 {
			pos++
		}
		if pos >= input.len {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated gzip FNAME')
		}
		pos++
	}
	if (flg & 0x10) != 0 {
		for pos < input.len && input[pos] != 0 {
			pos++
		}
		if pos >= input.len {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated gzip FCOMMENT')
		}
		pos++
	}
	if (flg & 0x02) != 0 {
		if pos + 2 > input.len {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated gzip FHCRC')
		}
		expected_hcrc := u16(input[pos]) | (u16(input[pos + 1]) << 8)
		actual_hcrc := u16(crc32_ieee(input[0..pos]) & u32(0xffff))
		if actual_hcrc != expected_hcrc {
			return errors.new_literal(err_corrupt_checksum, .corrupt, 'gzip header CRC16 mismatch')
		}
		pos += 2
	}
	mut out, consumed := inflate_raw(input[pos..], u64(pos), limits, mut bt)!
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	tpos := pos + consumed
	if tpos + 8 > input.len {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated gzip trailer')
	}
	if tpos + 8 < input.len {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'trailing bytes after gzip stream')
	}
	expected_crc := u32(input[tpos]) | (u32(input[tpos + 1]) << 8) | (u32(input[tpos + 2]) << 16) | (u32(input[tpos + 3]) << 24)
	actual_crc := crc32_ieee(out)
	if actual_crc != expected_crc {
		return errors.new_literal(err_corrupt_checksum, .corrupt, 'gzip CRC32 mismatch')
	}
	expected_isize := u32(input[tpos + 4]) | (u32(input[tpos + 5]) << 8) | (u32(input[tpos + 6]) << 16) | (u32(input[tpos + 7]) << 24)
	actual_isize := u32(u64(out.len) & u64(0xffffffff))
	if actual_isize != expected_isize {
		return errors.new_literal(err_corrupt_checksum, .corrupt, 'gzip ISIZE mismatch')
	}
	ok = true
	return out
}

struct BitWriter {
mut:
	buf     []u8
	bit_buf u64
	bit_cnt int
}

fn (mut bw BitWriter) write_bits(val u32, n int) ! {
	bw.bit_buf |= u64(val) << u64(bw.bit_cnt)
	bw.bit_cnt += n
	for bw.bit_cnt >= 8 {
		append_byte(mut bw.buf, u8(bw.bit_buf & u64(0xff)))!
		bw.bit_buf >>= 8
		bw.bit_cnt -= 8
	}
}

fn (mut bw BitWriter) flush_bits() ! {
	if bw.bit_cnt > 0 {
		append_byte(mut bw.buf, u8(bw.bit_buf & u64(0xff)))!
		bw.bit_buf = 0
		bw.bit_cnt = 0
	}
}

fn reverse_bits(code u32, len int) u32 {
	mut r := u32(0)
	mut c := code
	for i := 0; i < len; i++ {
		r = (r << 1) | (c & 1)
		c >>= 1
	}
	return r
}

fn write_fixed_literal(mut bw BitWriter, b u8) ! {
	if b < 144 {
		bw.write_bits(reverse_bits(u32(0x30) + u32(b), 8), 8)!
	} else {
		bw.write_bits(reverse_bits(u32(0x190) + u32(b - 144), 9), 9)!
	}
}

fn write_fixed_match(mut bw BitWriter, match_len int, dist int) ! {
	mut lidx := 0
	for lidx < 28 {
		if match_len < deflate_len_base[lidx + 1] {
			break
		}
		lidx++
	}
	sym := 257 + lidx
	if sym < 280 {
		bw.write_bits(reverse_bits(u32(sym - 256), 7), 7)!
	} else {
		bw.write_bits(reverse_bits(u32(0xc0) + u32(sym - 280), 8), 8)!
	}
	lextra := deflate_len_extra[lidx]
	if lextra > 0 {
		bw.write_bits(u32(match_len - deflate_len_base[lidx]), lextra)!
	}
	mut didx := 0
	for didx < 29 {
		if dist < deflate_dist_base[didx + 1] {
			break
		}
		didx++
	}
	bw.write_bits(reverse_bits(u32(didx), 5), 5)!
	dextra := deflate_dist_extra[didx]
	if dextra > 0 {
		bw.write_bits(u32(dist - deflate_dist_base[didx]), dextra)!
	}
}

fn deflate_stored(data []u8, mut out []u8) ! {
	if data.len == 0 {
		append_byte(mut out, 0x01)!
		append_byte(mut out, 0x00)!
		append_byte(mut out, 0x00)!
		append_byte(mut out, 0xff)!
		append_byte(mut out, 0xff)!
		return
	}
	mut pos := 0
	for pos < data.len {
		mut chunk := data.len - pos
		if chunk > 65535 {
			chunk = 65535
		}
		is_final := pos + chunk == data.len
		append_byte(mut out, if is_final { u8(0x01) } else { u8(0x00) })!
		u := u16(chunk)
		nu := u ^ u16(0xffff)
		append_byte(mut out, u8(u & 0xff))!
		append_byte(mut out, u8(u >> 8))!
		append_byte(mut out, u8(nu & 0xff))!
		append_byte(mut out, u8(nu >> 8))!
		append_slice(mut out, data[pos..pos + chunk])!
		pos += chunk
	}
}

fn deflate_raw(data []u8, level Level) ![]u8 {
	if level == .store {
		mut out := []u8{cap: data.len + 16}
		mut ok := false
		defer {
			if !ok {
				unsafe { out.free() }
			}
		}
		deflate_stored(data, mut out)!
		ok = true
		return out
	}
	mut bw := BitWriter{
		buf: []u8{cap: if data.len > 64 { data.len } else { 64 }}
	}
	mut ok := false
	defer {
		if !ok {
			unsafe { bw.buf.free() }
		}
	}
	if data.len == 0 {
		bw.write_bits(1, 1)!
		bw.write_bits(1, 2)!
		bw.write_bits(0, 7)!
		bw.flush_bits()!
		ok = true
		return bw.buf
	}
	bw.write_bits(1, 1)! // BFINAL = 1
	bw.write_bits(1, 2)! // BTYPE = 01 (fixed Huffman)

	mut head := []i32{len: 8192, init: -1}
	defer {
		unsafe { head.free() }
	}
	mut prev := []i32{len: data.len, init: -1}
	defer {
		unsafe { prev.free() }
	}
	max_chain := if level == .balanced { 16 } else { 2 }
	mut i := 0
	for i < data.len {
		mut best_len := 0
		mut best_dist := 0
		if i + 3 <= data.len {
			h := ((u32(data[i]) << 10) ^ (u32(data[i + 1]) << 5) ^ u32(data[i + 2])) & u32(8191)
			mut cur := head[h]
			prev[i] = cur
			head[h] = i32(i)
			mut steps := 0
			for cur >= 0 && steps < max_chain {
				dist := i - int(cur)
				if dist > 32768 {
					break
				}
				mut mlen := 0
				max_mlen := if data.len - i < 258 { data.len - i } else { 258 }
				for mlen < max_mlen && data[int(cur) + mlen] == data[i + mlen] {
					mlen++
				}
				if mlen >= 3 && mlen > best_len {
					best_len = mlen
					best_dist = dist
					if mlen == 258 {
						break
					}
				}
				cur = prev[cur]
				steps++
			}
		}
		if best_len >= 3 {
			write_fixed_match(mut bw, best_len, best_dist)!
			end := i + best_len
			i++
			for i < end {
				if i + 3 <= data.len {
					h2 := ((u32(data[i]) << 10) ^ (u32(data[i + 1]) << 5) ^ u32(data[i + 2])) & u32(8191)
					prev[i] = head[h2]
					head[h2] = i32(i)
				}
				i++
			}
		} else {
			write_fixed_literal(mut bw, data[i])!
			i++
		}
	}
	bw.write_bits(0, 7)! // EOB symbol 256 (7 zero bits)
	bw.flush_bits()!

	if level == .balanced && data.len <= 65535 && bw.buf.len > data.len + 5 {
		unsafe { bw.buf.free() }
		bw.buf = []u8{cap: data.len + 16}
		deflate_stored(data, mut bw.buf)!
	}
	ok = true
	return bw.buf
}

fn deflate_zlib(data []u8, level Level) ![]u8 {
	mut raw := deflate_raw(data, level)!
	defer {
		unsafe { raw.free() }
	}
	mut out := []u8{cap: raw.len + 6}
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	append_byte(mut out, 0x78)!
	append_byte(mut out, if level == .store { u8(0x01) } else { u8(0x9c) })!
	append_slice(mut out, raw)!
	chk := adler32(data)
	append_byte(mut out, u8((chk >> 24) & 0xff))!
	append_byte(mut out, u8((chk >> 16) & 0xff))!
	append_byte(mut out, u8((chk >> 8) & 0xff))!
	append_byte(mut out, u8(chk & 0xff))!
	ok = true
	return out
}

fn deflate_gzip(data []u8, level Level) ![]u8 {
	mut raw := deflate_raw(data, level)!
	defer {
		unsafe { raw.free() }
	}
	mut out := []u8{cap: raw.len + 18}
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	append_byte(mut out, 0x1f)!
	append_byte(mut out, 0x8b)!
	append_byte(mut out, 0x08)!
	append_byte(mut out, 0x00)!
	for _ in 0 .. 4 {
		append_byte(mut out, 0x00)!
	}
	append_byte(mut out, if level == .fast { u8(0x04) } else { u8(0x02) })!
	append_byte(mut out, 0xff)!
	append_slice(mut out, raw)!
	crc := crc32_ieee(data)
	append_byte(mut out, u8(crc & 0xff))!
	append_byte(mut out, u8((crc >> 8) & 0xff))!
	append_byte(mut out, u8((crc >> 16) & 0xff))!
	append_byte(mut out, u8((crc >> 24) & 0xff))!
	isz := u32(u64(data.len) & u64(0xffffffff))
	append_byte(mut out, u8(isz & 0xff))!
	append_byte(mut out, u8((isz >> 8) & 0xff))!
	append_byte(mut out, u8((isz >> 16) & 0xff))!
	append_byte(mut out, u8((isz >> 24) & 0xff))!
	ok = true
	return out
}
