// Module codec provides the library version constant, explicit byte-order and
// anti-DoS limit types, bounded binary Reader and Writer cursors, canonical
// LEB128/ZigZag varints, and CRC32C-verified binary framing.
module codec

import base.errors

pub const version = '0.3.1'
pub const frame_magic = [u8(`C`), `D`, `C`, `F`]!
pub const frame_header_bytes = 12
pub const frame_checksum_bytes = 4
pub const max_varint_bytes = 10

pub const err_invalid_policy = 30001
pub const err_invalid_limits = 30002
pub const err_uninitialized = 30003
pub const err_unexpected_eof = 30004
pub const err_buffer_too_small = 30005
pub const err_limit_exceeded = 30006
pub const err_varint_overflow = 30007
pub const err_non_canonical_varint = 30008
pub const err_invalid_frame = 30009
pub const err_corrupt_checksum = 30010
pub const err_invalid_utf8 = 30011
pub const err_out_of_bounds = 30012

// Endianness selects explicit byte order for multi-byte integer and float I/O.
// Zero value .unset fails closed with err_invalid_policy.
pub enum Endianness {
	unset
	little
	big
}

// ChecksumPolicy selects frame integrity verification behavior.
// Zero value .unset fails closed with err_invalid_policy.
pub enum ChecksumPolicy {
	unset
	crc32c
	none_checksum
}

// Limits enforces anti-DoS ceilings on frame sizes, nesting, element counts, and string lengths.
// Zero value Limits{} fails closed with err_invalid_limits.
pub struct Limits {
pub:
	max_frame_bytes   u64
	max_nesting_depth int
	max_elements      int
	max_string_bytes  u64
}

// validate verifies that every limit field is strictly positive.
pub fn (l Limits) validate() ! {
	if l.max_frame_bytes == 0 || l.max_nesting_depth <= 0 || l.max_elements <= 0
		|| l.max_string_bytes == 0 {
		return errors.new_literal(err_invalid_limits, .invalid_input, 'codec limits must have all fields > 0')
	}
}

fn validate_endianness(endian Endianness) ! {
	if endian == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'endianness policy must not be unset')
	}
}

fn validate_checksum_policy(checksum ChecksumPolicy) ! {
	if checksum == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'checksum policy must not be unset')
	}
}

fn ranges_overlap_bytes(a []u8, b []u8) bool {
	if a.len <= 0 || b.len <= 0 {
		return false
	}
	return ranges_overlap_raw(a.data, u64(a.len), b.data, u64(b.len))
}

fn ranges_overlap_raw(a_ptr voidptr, a_bytes u64, b_ptr voidptr, b_bytes u64) bool {
	if a_bytes == 0 || b_bytes == 0 {
		return false
	}
	a_start := u64(a_ptr)
	b_start := u64(b_ptr)
	return (a_start <= b_start && b_start - a_start < a_bytes)
		|| (b_start < a_start && a_start - b_start < b_bytes)
}
