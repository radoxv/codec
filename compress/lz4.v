module compress

import base.errors

const xxh_prime32_1 = u32(0x9e3779b1)
const xxh_prime32_2 = u32(0x85ebca77)
const xxh_prime32_3 = u32(0xc2b2ae3d)
const xxh_prime32_4 = u32(0x27d4eb2f)
const xxh_prime32_5 = u32(0x165667b1)

@[inline]
fn rotl32(x u32, r u32) u32 {
	return (x << r) | (x >> (32 - r))
}

@[inline]
fn read_u16_le(data []u8, pos int) u16 {
	return u16(data[pos]) | (u16(data[pos + 1]) << 8)
}

@[inline]
fn read_u32_le(data []u8, pos int) u32 {
	return u32(data[pos]) | (u32(data[pos + 1]) << 8) | (u32(data[pos + 2]) << 16) | (u32(data[pos + 3]) << 24)
}

@[inline]
fn read_u64_le(data []u8, pos int) u64 {
	lo := u64(read_u32_le(data, pos))
	hi := u64(read_u32_le(data, pos + 4))
	return lo | (hi << 32)
}

fn write_u16_le(mut out []u8, v u16) ! {
	append_byte(mut out, u8(v & 0xff))!
	append_byte(mut out, u8(v >> 8))!
}

fn write_u32_le(mut out []u8, v u32) ! {
	append_byte(mut out, u8(v & 0xff))!
	append_byte(mut out, u8((v >> 8) & 0xff))!
	append_byte(mut out, u8((v >> 16) & 0xff))!
	append_byte(mut out, u8((v >> 24) & 0xff))!
}

fn xxh32(data []u8, seed u32) u32 {
	return xxh32_range(data, 0, data.len, seed)
}

fn xxh32_range(data []u8, start int, end int, seed u32) u32 {
	n := end - start
	mut h := u32(0)
	mut pos := start
	if n >= 16 {
		mut v1 := seed + xxh_prime32_1 + xxh_prime32_2
		mut v2 := seed + xxh_prime32_2
		mut v3 := seed
		mut v4 := seed - xxh_prime32_1
		limit := end - 16
		for pos <= limit {
			v1 = rotl32(v1 + read_u32_le(data, pos) * xxh_prime32_2, 13) * xxh_prime32_1
			v2 = rotl32(v2 + read_u32_le(data, pos + 4) * xxh_prime32_2, 13) * xxh_prime32_1
			v3 = rotl32(v3 + read_u32_le(data, pos + 8) * xxh_prime32_2, 13) * xxh_prime32_1
			v4 = rotl32(v4 + read_u32_le(data, pos + 12) * xxh_prime32_2, 13) * xxh_prime32_1
			pos += 16
		}
		h = rotl32(v1, 1) + rotl32(v2, 7) + rotl32(v3, 12) + rotl32(v4, 18)
	} else {
		h = seed + xxh_prime32_5
	}
	h += u32(n)
	for end - pos >= 4 {
		h += read_u32_le(data, pos) * xxh_prime32_3
		h = rotl32(h, 17) * xxh_prime32_4
		pos += 4
	}
	for pos < end {
		h += u32(data[pos]) * xxh_prime32_5
		h = rotl32(h, 11) * xxh_prime32_1
		pos++
	}
	h ^= h >> 15
	h *= xxh_prime32_2
	h ^= h >> 13
	h *= xxh_prime32_3
	h ^= h >> 16
	return h
}

fn lz4_max_block_size(bd_id u8) int {
	return match bd_id {
		4 { 65536 }
		5 { 262144 }
		6 { 1048576 }
		7 { 4194304 }
		else { 0 }
	}
}

fn append_range_budgeted(mut buf []u8, src []u8, start int, end int, mut bt BudgetTracker) ! {
	n := end - start
	if n <= 0 {
		return
	}
	grow_buf_budgeted(mut buf, n, mut bt)!
	old_len := buf.len
	unsafe {
		vmemcpy(&u8(buf.data) + old_len, &u8(src.data) + start, n)
		buf.len = old_len + n
	}
}

fn lz4_decode_block_range(input []u8, blk_start int, blk_end int, max_blk int, dict_payload []u8, base_consumed u64, limits Limits, mut out []u8, mut bt BudgetTracker) ! {
	mut bpos := blk_start
	block_start_out := out.len
	for bpos < blk_end {
		token := input[bpos]
		bpos++
		mut lit_len := int(token >> 4)
		if lit_len == 15 {
			for {
				if bpos >= blk_end {
					return errors.new_literal(err_corrupt_stream, .corrupt, 'truncated lz4 literal length')
				}
				b := int(input[bpos])
				bpos++
				if u64(lit_len) + u64(b) > limits.max_output_bytes {
					return errors.new_literal(err_output_too_large, .limit_exceeded, 'lz4 literal length exceeds max_output_bytes')
				}
				lit_len += b
				if b != 255 {
					break
				}
			}
		}
		if lit_len > blk_end - bpos {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'lz4 literal run exceeds block')
		}
		if lit_len > max_blk - (out.len - block_start_out) {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'lz4 block output exceeds max block size')
		}
		limits.check(base_consumed + u64(bpos - blk_start + lit_len), u64(out.len) + u64(lit_len))!
		append_range_budgeted(mut out, input, bpos, bpos + lit_len, mut bt)!
		bpos += lit_len
		if bpos == blk_end {
			break
		}
		if blk_end - bpos < 2 {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'truncated lz4 match offset')
		}
		offset := int(read_u16_le(input, bpos))
		bpos += 2
		block_written := out.len - block_start_out
		if offset == 0 || (offset > block_written && offset - block_written > dict_payload.len) {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'lz4 match offset out of range')
		}
		mut match_len := int(token & 0x0f) + 4
		if (token & 0x0f) == 15 {
			for {
				if bpos >= blk_end {
					return errors.new_literal(err_corrupt_stream, .corrupt, 'truncated lz4 match length')
				}
				b := int(input[bpos])
				bpos++
				if u64(match_len) + u64(b) > limits.max_output_bytes {
					return errors.new_literal(err_output_too_large, .limit_exceeded, 'lz4 match length exceeds max_output_bytes')
				}
				match_len += b
				if b != 255 {
					break
				}
			}
		}
		if match_len > max_blk - block_written {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'lz4 block output exceeds max block size')
		}
		limits.check(base_consumed + u64(bpos - blk_start), u64(out.len) + u64(match_len))!
		grow_buf_budgeted(mut out, match_len, mut bt)!
		if offset > block_written {
			dict_tail := offset - block_written
			prefix := if match_len < dict_tail { match_len } else { dict_tail }
			unsafe {
				vmemcpy(&u8(out.data) + out.len, &u8(dict_payload.data) + (dict_payload.len - dict_tail),
					prefix)
				out.len += prefix
			}
			match_len -= prefix
		}
		if match_len > 0 {
			copy_match_fast(mut out, offset, match_len)
		}
	}
}

fn lz4_decode_frame(input []u8, limits Limits, dict &Dictionary, mut bt BudgetTracker) ![]u8 {
	if input.len < 7 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated lz4 frame header')
	}
	magic := read_u32_le(input, 0)
	if magic != u32(0x184d2204) {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid lz4 frame magic')
	}
	flg := input[4]
	bd := input[5]
	if (flg >> 6) != 1 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid lz4 frame version')
	}
	if (flg & 0x02) != 0 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'reserved lz4 FLG bit set')
	}
	b_indep := (flg & 0x20) != 0
	if !b_indep {
		return errors.new_literal(err_unsupported, .unsupported, 'lz4 dependent blocks not supported')
	}
	b_checksum := (flg & 0x10) != 0
	c_size_flag := (flg & 0x08) != 0
	c_checksum := (flg & 0x04) != 0
	dict_flag := (flg & 0x01) != 0
	if (bd & 0x8f) != 0 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'reserved lz4 BD bits set')
	}
	max_blk := lz4_max_block_size((bd >> 4) & 0x07)
	if max_blk == 0 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid lz4 block max size')
	}
	mut pos := 6
	mut content_size := u64(0)
	if c_size_flag {
		if input.len - pos < 8 {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated lz4 content size')
		}
		content_size = read_u64_le(input, pos)
		if content_size > limits.max_output_bytes {
			return errors.new_literal(err_output_too_large, .limit_exceeded, 'lz4 content size exceeds max_output_bytes')
		}
		pos += 8
	}
	mut frame_dict_id := u32(0)
	if dict_flag {
		if input.len - pos < 4 {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated lz4 dictionary id')
		}
		frame_dict_id = read_u32_le(input, pos)
		pos += 4
	}
	if dict == unsafe { nil } {
		if dict_flag {
			return errors.new_literal(err_dictionary_mismatch, .conflict, 'lz4 frame requires dictionary')
		}
	} else {
		if !dict_flag || frame_dict_id != dict.id() {
			return errors.new_literal(err_dictionary_mismatch, .conflict, 'lz4 dictionary id mismatch')
		}
	}
	if pos >= input.len {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated lz4 header checksum')
	}
	expected_hc := input[pos]
	actual_hc := u8((xxh32_range(input, 4, pos, 0) >> 8) & u32(0xff))
	if actual_hc != expected_hc {
		return errors.new_literal(err_corrupt_checksum, .corrupt, 'lz4 header checksum mismatch')
	}
	pos++

	mut dict_payload := []u8{}
	if dict != unsafe { nil } {
		dict_payload = dict.payload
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
	for {
		if input.len - pos < 4 {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated lz4 block header')
		}
		blk_raw := read_u32_le(input, pos)
		pos += 4
		if blk_raw == 0 {
			break
		}
		is_uncompressed := (blk_raw & u32(0x80000000)) != 0
		blk_size := int(blk_raw & u32(0x7fffffff))
		if blk_size > max_blk {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'lz4 block exceeds max block size')
		}
		if blk_size > input.len - pos {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated lz4 block data')
		}
		if b_checksum {
			if input.len - pos - blk_size < 4 {
				return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated lz4 block checksum')
			}
			expected_bc := read_u32_le(input, pos + blk_size)
			if xxh32_range(input, pos, pos + blk_size, 0) != expected_bc {
				return errors.new_literal(err_corrupt_checksum, .corrupt, 'lz4 block checksum mismatch')
			}
		}
		if is_uncompressed {
			limits.check(u64(pos + blk_size), u64(out.len) + u64(blk_size))!
			append_range_budgeted(mut out, input, pos, pos + blk_size, mut bt)!
		} else {
			lz4_decode_block_range(input, pos, pos + blk_size, max_blk, dict_payload, u64(pos),
				limits, mut out, mut bt)!
		}
		pos += blk_size
		if b_checksum {
			pos += 4
		}
	}
	if c_checksum {
		if input.len - pos < 4 {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated lz4 content checksum')
		}
		expected_cc := read_u32_le(input, pos)
		if xxh32(out, 0) != expected_cc {
			return errors.new_literal(err_corrupt_checksum, .corrupt, 'lz4 content checksum mismatch')
		}
		pos += 4
	}
	if c_size_flag && u64(out.len) != content_size {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'lz4 content size mismatch')
	}
	if pos != input.len {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'trailing bytes after lz4 frame')
	}
	ok = true
	return out
}

fn lz4_write_ext_len(mut out []u8, rem_in int) ! {
	mut rem := rem_in
	for rem >= 255 {
		append_byte(mut out, 255)!
		rem -= 255
	}
	append_byte(mut out, u8(rem))!
}

@[inline]
fn lz4_get_byte(block []u8, dict_payload []u8, idx int) u8 {
	if idx >= 0 {
		return block[idx]
	}
	return dict_payload[dict_payload.len + idx]
}

@[inline]
fn lz4_hash4(block []u8, dict_payload []u8, idx int) u32 {
	b0 := u32(lz4_get_byte(block, dict_payload, idx))
	b1 := u32(lz4_get_byte(block, dict_payload, idx + 1))
	b2 := u32(lz4_get_byte(block, dict_payload, idx + 2))
	b3 := u32(lz4_get_byte(block, dict_payload, idx + 3))
	v := b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
	return (v * u32(2654435761)) >> 20
}

fn lz4_encode_block(block []u8, dict_payload []u8, level Level) ![]u8 {
	mut out := []u8{cap: block.len + 16}
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	if block.len < 13 {
		token := u8(if block.len >= 15 { 15 } else { block.len }) << 4
		append_byte(mut out, token)!
		if block.len >= 15 {
			lz4_write_ext_len(mut out, block.len - 15)!
		}
		append_slice(mut out, block)!
		ok = true
		return out
	}
	mut table := []i32{len: 4096, init: -2147483648}
	defer {
		unsafe { table.free() }
	}
	if dict_payload.len >= 4 {
		mut di := -dict_payload.len
		for di <= -4 {
			h := lz4_hash4(block, dict_payload, di)
			table[h] = i32(di)
			di++
		}
	}
	mut anchor := 0
	mut i := 0
	mf_limit := block.len - 12
	match_limit := block.len - 5
	step_cap := if level == .fast { 1 } else { 1 }
	_ = step_cap
	for i <= mf_limit {
		h := lz4_hash4(block, dict_payload, i)
		ref := int(table[h])
		table[h] = i32(i)
		if ref != -2147483648 && i - ref > 0 && i - ref <= 65535
			&& lz4_get_byte(block, dict_payload, ref) == block[i]
			&& lz4_get_byte(block, dict_payload, ref + 1) == block[i + 1]
			&& lz4_get_byte(block, dict_payload, ref + 2) == block[i + 2]
			&& lz4_get_byte(block, dict_payload, ref + 3) == block[i + 3] {
			mut mlen := 4
			for i + mlen < match_limit
				&& lz4_get_byte(block, dict_payload, ref + mlen) == block[i + mlen] {
				mlen++
			}
			lit_len := i - anchor
			tok_lit := if lit_len >= 15 { 15 } else { lit_len }
			m_code := mlen - 4
			tok_match := if m_code >= 15 { 15 } else { m_code }
			append_byte(mut out, u8((tok_lit << 4) | tok_match))!
			if lit_len >= 15 {
				lz4_write_ext_len(mut out, lit_len - 15)!
			}
			append_slice(mut out, block[anchor..i])!
			write_u16_le(mut out, u16(i - ref))!
			if m_code >= 15 {
				lz4_write_ext_len(mut out, m_code - 15)!
			}
			i += mlen
			anchor = i
		} else {
			i++
		}
	}
	last_lits := block.len - anchor
	tok_lit := if last_lits >= 15 { 15 } else { last_lits }
	append_byte(mut out, u8(tok_lit << 4))!
	if last_lits >= 15 {
		lz4_write_ext_len(mut out, last_lits - 15)!
	}
	append_slice(mut out, block[anchor..block.len])!
	ok = true
	return out
}

fn lz4_encode_frame(data []u8, level Level, dict &Dictionary) ![]u8 {
	has_dict := dict != unsafe { nil }
	mut out := []u8{cap: data.len + 32}
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	write_u32_le(mut out, u32(0x184d2204))!
	flg := u8(0x64) | (if has_dict { u8(0x01) } else { u8(0x00) })
	bd := u8(0x40)
	append_byte(mut out, flg)!
	append_byte(mut out, bd)!
	if has_dict {
		write_u32_le(mut out, dict.id())!
	}
	hc := u8((xxh32(out[4..], 0) >> 8) & u32(0xff))
	append_byte(mut out, hc)!

	mut dict_payload := []u8{}
	if has_dict {
		dict_payload = dict.payload
	}

	mut pos := 0
	for pos < data.len {
		mut blk_len := data.len - pos
		if blk_len > 65536 {
			blk_len = 65536
		}
		blk := data[pos..pos + blk_len]
		if level == .store {
			write_u32_le(mut out, u32(blk_len) | u32(0x80000000))!
			append_slice(mut out, blk)!
		} else {
			mut comp := lz4_encode_block(blk, dict_payload, level)!
			if comp.len >= blk_len {
				unsafe { comp.free() }
				write_u32_le(mut out, u32(blk_len) | u32(0x80000000))!
				append_slice(mut out, blk)!
			} else {
				write_u32_le(mut out, u32(comp.len))!
				append_slice(mut out, comp)!
				unsafe { comp.free() }
			}
		}
		pos += blk_len
	}
	write_u32_le(mut out, u32(0))!
	write_u32_le(mut out, xxh32(data, 0))!
	ok = true
	return out
}
