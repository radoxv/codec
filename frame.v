module codec

import base.errors
import io
import kernels.bits
import memory

// FrameView is a non-owning view of a decoded frame payload.
pub struct FrameView {
pub:
	payload           []u8
	checksum_verified bool
	crc32c            u32
}

// OwnedFrame is a single-owner decoded frame returned by read_frame_from.
// Call destroy() idempotently when done under -gc none.
pub struct OwnedFrame {
mut:
	buf      []u8
	verified bool
	crc      u32
	valid    bool
}

// payload returns a borrowed view of the frame payload (empty if destroyed).
pub fn (f &OwnedFrame) payload() []u8 {
	if !f.valid {
		return []u8{}
	}
	return f.buf
}

// checksum_verified reports whether a CRC32C trailer was present and verified.
pub fn (f &OwnedFrame) checksum_verified() bool {
	return f.valid && f.verified
}

// crc32c returns the verified CRC32C value (0 if unverified or destroyed).
pub fn (f &OwnedFrame) crc32c() u32 {
	if !f.valid {
		return 0
	}
	return f.crc
}

// destroy zeroes and frees the owned payload buffer; strictly idempotent.
pub fn (mut f OwnedFrame) destroy() {
	if !f.valid {
		return
	}
	f.valid = false
	memory.zeroize_bytes(mut f.buf)
	unsafe { f.buf.free() }
	f.buf = []u8{}
	f.verified = false
	f.crc = 0
}

fn free_empty_ierror(e IError) {
	unsafe {
		free(e._object)
	}
}

fn effective_payload_cap(limits Limits) u64 {
	max_alloc := u64(max_int - frame_header_bytes - frame_checksum_bytes)
	return if limits.max_frame_bytes < max_alloc { limits.max_frame_bytes } else { max_alloc }
}

fn parse_frame_header(hdr []u8, checksum ChecksumPolicy, limits Limits) !(u32, bool) {
	validate_checksum_policy(checksum)!
	limits.validate()!
	if hdr.len < frame_header_bytes {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF reading frame header')
	}
	if hdr[0] != frame_magic[0] || hdr[1] != frame_magic[1] || hdr[2] != frame_magic[2]
		|| hdr[3] != frame_magic[3] {
		return errors.new_literal(err_invalid_frame, .corrupt, 'invalid frame magic')
	}
	if hdr[4] != 1 {
		return errors.new_literal(err_invalid_frame, .corrupt, 'unsupported frame version')
	}
	flags := hdr[5]
	if (flags & 0xfe) != 0 {
		return errors.new_literal(err_invalid_frame, .corrupt, 'non-zero reserved frame flag bits')
	}
	if hdr[6] != 0 || hdr[7] != 0 {
		return errors.new_literal(err_invalid_frame, .corrupt, 'non-zero reserved frame header bytes')
	}
	has_crc := (flags & 1) == 1
	if checksum == .crc32c && !has_crc {
		return errors.new_literal(err_invalid_frame, .corrupt, 'frame missing required CRC32C flag')
	}
	if checksum == .none_checksum && has_crc {
		return errors.new_literal(err_invalid_frame, .corrupt, 'frame has CRC32C flag under none_checksum policy')
	}
	payload_len := u32(hdr[8]) | (u32(hdr[9]) << 8) | (u32(hdr[10]) << 16) | (u32(hdr[11]) << 24)
	if u64(payload_len) > effective_payload_cap(limits) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'frame payload_len exceeds limits.max_frame_bytes')
	}
	return payload_len, has_crc
}

// encode_frame_into encodes payload into dst with the 12-byte header and optional 4-byte CRC32C trailer.
// Error-atomic: dst is untouched on policy, limit, space, or overlap errors.
pub fn encode_frame_into(mut dst []u8, payload []u8, checksum ChecksumPolicy, limits Limits) !int {
	validate_checksum_policy(checksum)!
	limits.validate()!
	if u64(payload.len) > effective_payload_cap(limits) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'frame payload exceeds limits.max_frame_bytes')
	}
	has_crc := checksum == .crc32c
	trailer_len := if has_crc { frame_checksum_bytes } else { 0 }
	total_len := frame_header_bytes + payload.len + trailer_len
	if dst.len < total_len {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small for frame')
	}
	if payload.len > 0 && ranges_overlap_bytes(payload, dst[..total_len]) {
		return errors.new_literal(err_invalid_policy, .conflict, 'payload and destination buffers overlap')
	}
	dst[0] = frame_magic[0]
	dst[1] = frame_magic[1]
	dst[2] = frame_magic[2]
	dst[3] = frame_magic[3]
	dst[4] = 1
	dst[5] = if has_crc { u8(1) } else { u8(0) }
	dst[6] = 0
	dst[7] = 0
	plen := u32(payload.len)
	dst[8] = u8(plen & 0xff)
	dst[9] = u8((plen >> 8) & 0xff)
	dst[10] = u8((plen >> 16) & 0xff)
	dst[11] = u8((plen >> 24) & 0xff)
	if payload.len > 0 {
		unsafe {
			vmemcpy(&dst[frame_header_bytes], payload.data, payload.len)
		}
	}
	if has_crc {
		off := frame_header_bytes + payload.len
		crc := bits.crc32c(dst[..off])
		dst[off] = u8(crc & 0xff)
		dst[off + 1] = u8((crc >> 8) & 0xff)
		dst[off + 2] = u8((crc >> 16) & 0xff)
		dst[off + 3] = u8((crc >> 24) & 0xff)
	}
	return total_len
}

// decode_frame validates and decodes a single frame from src, returning (FrameView, bytes_consumed).
pub fn decode_frame(src []u8, checksum ChecksumPolicy, limits Limits) !(FrameView, int) {
	validate_checksum_policy(checksum)!
	limits.validate()!
	if src.len < frame_header_bytes {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF decoding frame header')
	}
	payload_len_u32, has_crc := parse_frame_header(src[..frame_header_bytes], checksum,
		limits)!
	payload_len := int(payload_len_u32)
	trailer_len := if has_crc { frame_checksum_bytes } else { 0 }
	total_len := frame_header_bytes + payload_len + trailer_len
	if src.len < total_len {
		return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF decoding frame payload or trailer')
	}
	mut actual_crc := u32(0)
	if has_crc {
		off := frame_header_bytes + payload_len
		expected_crc := u32(src[off]) | (u32(src[off + 1]) << 8) | (u32(src[off + 2]) << 16) | (u32(src[off + 3]) << 24)
		actual_crc = bits.crc32c(src[..off])
		if actual_crc != expected_crc {
			return errors.new_literal(err_corrupt_checksum, .corrupt, 'frame CRC32C checksum mismatch')
		}
	}
	return FrameView{
		payload:           src[frame_header_bytes..frame_header_bytes + payload_len]
		checksum_verified: has_crc
		crc32c:            actual_crc
	}, total_len
}

// read_next_frame reads the next frame from r.
// Returns (FrameView{}, false) on clean EOF at frame boundary; error-atomic on any failure.
pub fn read_next_frame(mut r Reader, checksum ChecksumPolicy) !(FrameView, bool) {
	validate_checksum_policy(checksum)!
	if r.is_eof() {
		return FrameView{}, false
	}
	fv, consumed := decode_frame(r.data[r.pos..], checksum, r.limits)!
	r.pos += consumed
	return fv, true
}

fn write_all_stream[W](mut w W, data []u8) ! {
	mut written := 0
	for written < data.len {
		n := w.write(data[written..]) or { // vlint:allow(VL006): io.Eof freed via free_empty_ierror before smartcast
			is_eof := err is io.Eof
			if is_eof {
				free_empty_ierror(err)
				return errors.new_literal(err_unexpected_eof, .corrupt, 'stream write failed')
			}
			return err
		}
		if n <= 0 {
			return errors.new_literal(err_unexpected_eof, .corrupt, 'stream write returned zero bytes')
		}
		written += n
	}
}

// write_frame_to writes a complete frame to streaming writer W, looping on short writes.
// Non-atomic on transport I/O: already-written bytes cannot be retracted on mid-stream failure.
pub fn write_frame_to[W](mut w W, payload []u8, checksum ChecksumPolicy, limits Limits) !int {
	validate_checksum_policy(checksum)!
	limits.validate()!
	if u64(payload.len) > effective_payload_cap(limits) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'frame payload exceeds limits.max_frame_bytes')
	}
	has_crc := checksum == .crc32c
	mut hdr := []u8{len: frame_header_bytes}
	defer {
		unsafe { hdr.free() }
	}
	hdr[0] = frame_magic[0]
	hdr[1] = frame_magic[1]
	hdr[2] = frame_magic[2]
	hdr[3] = frame_magic[3]
	hdr[4] = 1
	hdr[5] = if has_crc { u8(1) } else { u8(0) }
	hdr[6] = 0
	hdr[7] = 0
	plen := u32(payload.len)
	hdr[8] = u8(plen & 0xff)
	hdr[9] = u8((plen >> 8) & 0xff)
	hdr[10] = u8((plen >> 16) & 0xff)
	hdr[11] = u8((plen >> 24) & 0xff)
	write_all_stream(mut w, hdr)!
	if payload.len > 0 {
		write_all_stream(mut w, payload)!
	}
	if has_crc {
		mut crc := bits.crc32c_init()
		crc = bits.crc32c_update(crc, hdr)
		if payload.len > 0 {
			crc = bits.crc32c_update(crc, payload)
		}
		final_crc := bits.crc32c_finalize(crc)
		mut tr := []u8{len: frame_checksum_bytes}
		defer {
			unsafe { tr.free() }
		}
		tr[0] = u8(final_crc & 0xff)
		tr[1] = u8((final_crc >> 8) & 0xff)
		tr[2] = u8((final_crc >> 16) & 0xff)
		tr[3] = u8((final_crc >> 24) & 0xff)
		write_all_stream(mut w, tr)!
		return frame_header_bytes + payload.len + frame_checksum_bytes
	}
	return frame_header_bytes + payload.len
}

// read_frame_from reads a complete frame from streaming reader R, looping on short reads.
// Returns (OwnedFrame{}, false) on clean EOF at frame boundary; err_unexpected_eof on mid-frame EOF.
pub fn read_frame_from[R](mut r R, checksum ChecksumPolicy, limits Limits) !(OwnedFrame, bool) {
	validate_checksum_policy(checksum)!
	limits.validate()!
	mut hdr := []u8{len: frame_header_bytes}
	defer {
		unsafe { hdr.free() }
	}
	mut hdr_read := 0
	for hdr_read < frame_header_bytes {
		n := r.read(mut hdr[hdr_read..]) or { // vlint:allow(VL006): io.Eof freed via free_empty_ierror before smartcast
			is_eof := err is io.Eof
			if !is_eof {
				return err
			}
			free_empty_ierror(err)
			if hdr_read == 0 {
				return OwnedFrame{}, false
			}
			return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF in frame header')
		}
		if n <= 0 {
			if hdr_read == 0 {
				return OwnedFrame{}, false
			}
			return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF in frame header')
		}
		hdr_read += n
	}
	payload_len_u32, has_crc := parse_frame_header(hdr, checksum, limits)!
	payload_len := int(payload_len_u32)
	mut payload := if payload_len > 0 { []u8{len: payload_len} } else { []u8{} }
	mut pay_read := 0
	for pay_read < payload_len {
		n := r.read(mut payload[pay_read..]) or { // vlint:allow(VL006): io.Eof freed via free_empty_ierror before smartcast
			is_eof := err is io.Eof
			memory.zeroize_bytes(mut payload)
			unsafe { payload.free() }
			if !is_eof {
				return err
			}
			free_empty_ierror(err)
			return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF in frame payload')
		}
		if n <= 0 {
			memory.zeroize_bytes(mut payload)
			unsafe { payload.free() }
			return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF in frame payload')
		}
		pay_read += n
	}
	if has_crc {
		mut tr := []u8{len: frame_checksum_bytes}
		defer {
			unsafe { tr.free() }
		}
		mut tr_read := 0
		for tr_read < frame_checksum_bytes {
			n := r.read(mut tr[tr_read..]) or { // vlint:allow(VL006): io.Eof freed via free_empty_ierror before smartcast
				is_eof := err is io.Eof
				memory.zeroize_bytes(mut payload)
				unsafe { payload.free() }
				if !is_eof {
					return err
				}
				free_empty_ierror(err)
				return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF in frame checksum trailer')
			}
			if n <= 0 {
				memory.zeroize_bytes(mut payload)
				unsafe { payload.free() }
				return errors.new_literal(err_unexpected_eof, .corrupt, 'unexpected EOF in frame checksum trailer')
			}
			tr_read += n
		}
		mut crc := bits.crc32c_init()
		crc = bits.crc32c_update(crc, hdr)
		if payload.len > 0 {
			crc = bits.crc32c_update(crc, payload)
		}
		stream_crc := bits.crc32c_finalize(crc)
		expected_stream_crc := u32(tr[0]) | (u32(tr[1]) << 8) | (u32(tr[2]) << 16) | (u32(tr[3]) << 24)
		if stream_crc != expected_stream_crc {
			memory.zeroize_bytes(mut payload)
			unsafe { payload.free() }
			return errors.new_literal(err_corrupt_checksum, .corrupt, 'frame CRC32C checksum mismatch')
		}
		return OwnedFrame{
			buf:      payload
			verified: true
			crc:      stream_crc
			valid:    true
		}, true
	}
	return OwnedFrame{
		buf:      payload
		verified: false
		crc:      0
		valid:    true
	}, true
}
