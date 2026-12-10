module text

// CodepointSpan represents a decoded Unicode scalar value and its UTF-8 byte span [start..end).
pub struct CodepointSpan {
pub:
	cp    u32
	start int
	end   int
}

// CodepointIter iterates over validated UTF-8 codepoints with zero heap allocation.
pub struct CodepointIter {
	ptr   &u8 = unsafe { nil }
	len   int
	valid bool
mut:
	pos int
}

// next returns the next CodepointSpan or none when exhausted.
pub fn (mut it CodepointIter) next() ?CodepointSpan {
	if !it.valid || it.pos >= it.len || it.ptr == unsafe { nil } {
		return none
	}
	start := it.pos
	cp, n := utf8_decode_at(it.ptr, it.len, start)
	if n <= 0 {
		return none
	}
	it.pos = start + n
	return CodepointSpan{
		cp:    cp
		start: start
		end:   it.pos
	}
}

@[inline]
fn utf8_decode_at(ptr &u8, len int, pos int) (u32, int) {
	if pos < 0 || pos >= len || ptr == unsafe { nil } {
		return 0, 0
	}
	b0 := unsafe { ptr[pos] }
	if b0 < 0x80 {
		return u32(b0), 1
	}
	if (b0 & 0xe0) == 0xc0 && pos + 1 < len {
		b1 := unsafe { ptr[pos + 1] }
		return (u32(b0 & 0x1f) << 6) | u32(b1 & 0x3f), 2
	}
	if (b0 & 0xf0) == 0xe0 && pos + 2 < len {
		b1 := unsafe { ptr[pos + 1] }
		b2 := unsafe { ptr[pos + 2] }
		return (u32(b0 & 0x0f) << 12) | (u32(b1 & 0x3f) << 6) | u32(b2 & 0x3f), 3
	}
	if (b0 & 0xf8) == 0xf0 && pos + 3 < len {
		b1 := unsafe { ptr[pos + 1] }
		b2 := unsafe { ptr[pos + 2] }
		b3 := unsafe { ptr[pos + 3] }
		return (u32(b0 & 0x07) << 18) | (u32(b1 & 0x3f) << 12) | (u32(b2 & 0x3f) << 6) | u32(b3 & 0x3f), 4
	}
	return 0, 0
}

@[inline]
fn utf8_cp_byte_len(cp u32) int {
	if cp <= 0x7f {
		return 1
	}
	if cp <= 0x7ff {
		return 2
	}
	if cp <= 0xffff {
		return 3
	}
	return 4
}

@[inline]
fn utf8_encode_into(cp u32, mut dst []u8, pos int) int {
	if cp <= 0x7f {
		dst[pos] = u8(cp)
		return 1
	}
	if cp <= 0x7ff {
		dst[pos] = u8(0xc0 | (cp >> 6))
		dst[pos + 1] = u8(0x80 | (cp & 0x3f))
		return 2
	}
	if cp <= 0xffff {
		dst[pos] = u8(0xe0 | (cp >> 12))
		dst[pos + 1] = u8(0x80 | ((cp >> 6) & 0x3f))
		dst[pos + 2] = u8(0x80 | (cp & 0x3f))
		return 3
	}
	dst[pos] = u8(0xf0 | (cp >> 18))
	dst[pos + 1] = u8(0x80 | ((cp >> 12) & 0x3f))
	dst[pos + 2] = u8(0x80 | ((cp >> 6) & 0x3f))
	dst[pos + 3] = u8(0x80 | (cp & 0x3f))
	return 4
}
