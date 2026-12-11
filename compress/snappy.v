module compress

import base.errors
import kernels.bits

const snappy_stream_id = [u8(0xff), 0x06, 0x00, 0x00, 0x73, 0x4e, 0x61, 0x50, 0x70, 0x59]!

@[inline]
fn snappy_mask_crc(data []u8) u32 {
	c := bits.crc32c(data)
	return ((c >> 15) | (c << 17)) + u32(0xa282ead8)
}

fn snappy_read_varint(block []u8, start_pos int) !(u32, int) {
	mut pos := start_pos
	mut val := u32(0)
	mut shift := u32(0)
	for i := 0; i < 5; i++ {
		if pos >= block.len {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'truncated snappy varint')
		}
		b := block[pos]
		pos++
		if i == 4 && (b & 0xf0) != 0 {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'snappy varint overflow')
		}
		val |= u32(b & 0x7f) << shift
		if (b & 0x80) == 0 {
			return val, pos
		}
		shift += 7
	}
	return errors.new_literal(err_corrupt_stream, .corrupt, 'snappy varint too long')
}

fn snappy_write_varint(mut out []u8, val_in u32) ! {
	mut v := val_in
	for v >= 0x80 {
		append_byte(mut out, u8((v & 0x7f) | 0x80))!
		v >>= 7
	}
	append_byte(mut out, u8(v))!
}

fn snappy_decode_block_into(block []u8, base_consumed u64, base_out_offset u64, limits Limits, mut out []u8, mut bt BudgetTracker) ! {
	uncomp_u32, mut pos := snappy_read_varint(block, 0)!
	uncomp_len := int(uncomp_u32)
	if uncomp_len > 65536 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'snappy chunk uncompressed length exceeds 65536')
	}
	chunk_start := out.len
	if base_out_offset + u64(chunk_start) + u64(uncomp_len) > limits.max_output_bytes {
		return errors.new_literal(err_output_too_large, .limit_exceeded, 'decompressed output exceeds max_output_bytes')
	}
	for pos < block.len {
		tag := block[pos]
		pos++
		kind := tag & 0x03
		if kind == 0 {
			mut lit_len := int(tag >> 2) + 1
			if lit_len > 60 {
				nbytes := lit_len - 60
				if nbytes > block.len - pos {
					return errors.new_literal(err_corrupt_stream, .corrupt, 'truncated snappy literal length')
				}
				mut l := u32(0)
				for j := 0; j < nbytes; j++ {
					l |= u32(block[pos + j]) << u32(j * 8)
				}
				pos += nbytes
				if l >= 65536 {
					return errors.new_literal(err_corrupt_stream, .corrupt, 'snappy literal length exceeds chunk')
				}
				lit_len = int(l) + 1
			}
			if lit_len > block.len - pos {
				return errors.new_literal(err_corrupt_stream, .corrupt, 'snappy literal exceeds block')
			}
			limits.check(base_consumed + u64(pos + lit_len), base_out_offset + u64(out.len) +
				u64(lit_len))!
			if (out.len - chunk_start) + lit_len > uncomp_len {
				return errors.new_literal(err_corrupt_stream, .corrupt, 'snappy block output exceeds declared length')
			}
			append_slice_budgeted(mut out, block[pos..pos + lit_len], mut bt)!
			pos += lit_len
		} else {
			mut copy_len := 0
			mut offset := u64(0)
			if kind == 1 {
				copy_len = int((tag >> 2) & 0x07) + 4
				if pos >= block.len {
					return errors.new_literal(err_corrupt_stream, .corrupt, 'truncated snappy copy1 offset')
				}
				offset = (u64(tag & 0xe0) << 3) | u64(block[pos])
				pos++
			} else if kind == 2 {
				copy_len = int(tag >> 2) + 1
				if block.len - pos < 2 {
					return errors.new_literal(err_corrupt_stream, .corrupt, 'truncated snappy copy2 offset')
				}
				offset = u64(read_u16_le(block, pos))
				pos += 2
			} else {
				copy_len = int(tag >> 2) + 1
				if block.len - pos < 4 {
					return errors.new_literal(err_corrupt_stream, .corrupt, 'truncated snappy copy4 offset')
				}
				offset = u64(read_u32_le(block, pos))
				pos += 4
			}
			if offset == 0 || offset > u64(out.len - chunk_start) {
				return errors.new_literal(err_corrupt_stream, .corrupt, 'snappy copy offset out of range')
			}
			limits.check(base_consumed + u64(pos), base_out_offset + u64(out.len) + u64(copy_len))!
			if (out.len - chunk_start) + copy_len > uncomp_len {
				return errors.new_literal(err_corrupt_stream, .corrupt, 'snappy copy exceeds declared length')
			}
			off_i := int(offset)
			grow_buf_budgeted(mut out, copy_len, mut bt)!
			for m := 0; m < copy_len; m++ {
				out << out[out.len - off_i]
			}
		}
	}
	if out.len - chunk_start != uncomp_len {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'snappy block length mismatch')
	}
}

fn snappy_decode_chunk(ctype u8, chunk []u8, base_consumed u64, base_out_offset u64, limits Limits, mut out []u8, mut bt BudgetTracker) ! {
	if ctype == 0x00 {
		if chunk.len < 4 {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'snappy compressed chunk missing crc')
		}
		expected_crc := read_u32_le(chunk, 0)
		chunk_start := out.len
		snappy_decode_block_into(chunk[4..], base_consumed + 4, base_out_offset, limits, mut
			out, mut bt)!
		actual_crc := snappy_mask_crc(out[chunk_start..])
		if actual_crc != expected_crc {
			return errors.new_literal(err_corrupt_checksum, .corrupt, 'snappy chunk crc32c mismatch')
		}
	} else if ctype == 0x01 {
		if chunk.len < 4 || chunk.len - 4 > 65536 {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid snappy uncompressed chunk length')
		}
		expected_crc := read_u32_le(chunk, 0)
		payload := chunk[4..]
		limits.check(base_consumed + u64(chunk.len), base_out_offset + u64(out.len) +
			u64(payload.len))!
		actual_crc := snappy_mask_crc(payload)
		if actual_crc != expected_crc {
			return errors.new_literal(err_corrupt_checksum, .corrupt, 'snappy uncompressed chunk crc32c mismatch')
		}
		append_slice_budgeted(mut out, payload, mut bt)!
	} else if ctype == 0xff {
		if chunk.len != 6 {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid snappy stream identifier chunk')
		}
		for j := 0; j < 6; j++ {
			if chunk[j] != snappy_stream_id[4 + j] {
				return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid snappy stream identifier payload')
			}
		}
	} else if ctype >= 0x80 && ctype <= 0xfe {
		// Skippable chunk; bounded by max_input_bytes
	} else {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'unsupported unskippable snappy chunk')
	}
}

fn snappy_decode_frame(input []u8, limits Limits, mut bt BudgetTracker) ![]u8 {
	if input.len < 10 {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated snappy stream identifier')
	}
	for i := 0; i < 10; i++ {
		if input[i] != snappy_stream_id[i] {
			return errors.new_literal(err_corrupt_stream, .corrupt, 'invalid snappy stream identifier')
		}
	}
	mut pos := 10
	init_cap := if limits.max_memory_bytes < 64 { int(limits.max_memory_bytes) } else { 64 }
	bt.reserve(u64(init_cap))!
	mut out := []u8{cap: init_cap}
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	for pos < input.len {
		if input.len - pos < 4 {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated snappy chunk header')
		}
		ctype := input[pos]
		clen := int(u32(input[pos + 1]) | (u32(input[pos + 2]) << 8) | (u32(input[pos + 3]) << 16))
		pos += 4
		if clen > input.len - pos {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'truncated snappy chunk payload')
		}
		snappy_decode_chunk(ctype, input[pos..pos + clen], u64(pos), u64(0), limits, mut
			out, mut bt)!
		pos += clen
	}
	ok = true
	return out
}

fn snappy_write_literals(mut out []u8, lits []u8) ! {
	if lits.len == 0 {
		return
	}
	n := lits.len - 1
	if n < 60 {
		append_byte(mut out, u8(n << 2))!
	} else if n <= 0xff {
		append_byte(mut out, u8(60 << 2))!
		append_byte(mut out, u8(n))!
	} else {
		append_byte(mut out, u8(61 << 2))!
		append_byte(mut out, u8(n & 0xff))!
		append_byte(mut out, u8(n >> 8))!
	}
	append_slice(mut out, lits)!
}

fn snappy_encode_block(block []u8) ![]u8 {
	mut out := []u8{cap: block.len + 16}
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	snappy_write_varint(mut out, u32(block.len))!
	if block.len < 8 {
		snappy_write_literals(mut out, block)!
		ok = true
		return out
	}
	mut table := []i32{len: 4096, init: -1}
	defer {
		unsafe { table.free() }
	}
	mut anchor := 0
	mut i := 0
	limit := block.len - 4
	for i <= limit {
		v := read_u32_le(block, i)
		h := (v * u32(0x1e35a7bd)) >> 20
		ref := int(table[h])
		table[h] = i32(i)
		if ref >= 0 && i - ref > 0 && i - ref <= 65535 && read_u32_le(block, ref) == v {
			mut mlen := 4
			for i + mlen < block.len && mlen < 64 && block[ref + mlen] == block[i + mlen] {
				mlen++
			}
			if i > anchor {
				snappy_write_literals(mut out, block[anchor..i])!
			}
			offset := i - ref
			if mlen <= 11 && offset < 2048 {
				tag := u8(1) | (u8(mlen - 4) << 2) | (u8((offset >> 8) & 0x07) << 5)
				append_byte(mut out, tag)!
				append_byte(mut out, u8(offset & 0xff))!
			} else {
				tag := u8(2) | (u8(mlen - 1) << 2)
				append_byte(mut out, tag)!
				write_u16_le(mut out, u16(offset))!
			}
			i += mlen
			anchor = i
		} else {
			i++
		}
	}
	if anchor < block.len {
		snappy_write_literals(mut out, block[anchor..block.len])!
	}
	ok = true
	return out
}

fn snappy_encode_frame(data []u8, level Level) ![]u8 {
	mut out := []u8{cap: data.len + 32}
	mut ok := false
	defer {
		if !ok {
			unsafe { out.free() }
		}
	}
	for b in snappy_stream_id {
		append_byte(mut out, b)!
	}
	mut pos := 0
	for pos < data.len {
		mut blk_len := data.len - pos
		if blk_len > 65536 {
			blk_len = 65536
		}
		blk := data[pos..pos + blk_len]
		mcrc := snappy_mask_crc(blk)
		if level == .store {
			clen := u32(blk.len + 4)
			append_byte(mut out, 0x01)!
			append_byte(mut out, u8(clen & 0xff))!
			append_byte(mut out, u8((clen >> 8) & 0xff))!
			append_byte(mut out, u8((clen >> 16) & 0xff))!
			write_u32_le(mut out, mcrc)!
			append_slice(mut out, blk)!
		} else {
			mut comp := snappy_encode_block(blk)!
			if comp.len >= blk.len {
				unsafe { comp.free() }
				clen := u32(blk.len + 4)
				append_byte(mut out, 0x01)!
				append_byte(mut out, u8(clen & 0xff))!
				append_byte(mut out, u8((clen >> 8) & 0xff))!
				append_byte(mut out, u8((clen >> 16) & 0xff))!
				write_u32_le(mut out, mcrc)!
				append_slice(mut out, blk)!
			} else {
				clen := u32(comp.len + 4)
				append_byte(mut out, 0x00)!
				append_byte(mut out, u8(clen & 0xff))!
				append_byte(mut out, u8((clen >> 8) & 0xff))!
				append_byte(mut out, u8((clen >> 16) & 0xff))!
				write_u32_le(mut out, mcrc)!
				append_slice(mut out, comp)!
				unsafe { comp.free() }
			}
		}
		pos += blk_len
	}
	ok = true
	return out
}
