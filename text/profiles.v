module text

import base.errors

// UnicodeProfile selects the pinned Unicode Character Database (UCD) version
// used by profile-aware normalization, grapheme segmentation, and property queries.
// Zero value .unset fails closed with err_invalid_policy.
pub enum UnicodeProfile {
	unset
	u16_0
	u18_0
}

const ucd_u16_0_table_hash = [
	u8(0x09),
	0x84,
	0x72,
	0xb3,
	0x94,
	0x63,
	0x4f,
	0x89,
	0x44,
	0x74,
	0xfe,
	0xf5,
	0x39,
	0xe0,
	0x2d,
	0x72,
	0x0f,
	0xeb,
	0x3e,
	0x41,
	0x90,
	0x23,
	0x6e,
	0x42,
	0xaf,
	0xa9,
	0x7d,
	0x77,
	0x84,
	0x68,
	0x50,
	0x93,
]!

const ucd_u16_0_table_hash_hex = '098472b394634f894474fef539e02d720feb3e4190236e42afa97d7784685093'

const ucd_u18_0_table_hash = [
	u8(0x13),
	0xdb,
	0x9b,
	0x4f,
	0xce,
	0x58,
	0xfa,
	0xd6,
	0xd4,
	0x8f,
	0xab,
	0xa7,
	0xe4,
	0xf7,
	0xeb,
	0x11,
	0xc0,
	0x6c,
	0x41,
	0xde,
	0xea,
	0x79,
	0xf1,
	0x13,
	0xbc,
	0x14,
	0x79,
	0x52,
	0xd9,
	0x5e,
	0xae,
	0x24,
]!

const ucd_u18_0_table_hash_hex = '13db9b4fce58fad6d48faba7e4f7eb11c06c41deea79f113bc147952d95eae24'

// validate checks that p is an explicitly selected supported UnicodeProfile.
pub fn (p UnicodeProfile) validate() ! {
	if p != .u16_0 && p != .u18_0 {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'unicode profile must not be unset')
	}
}

// version returns the pinned Unicode version string literal ('16.0.0' or '18.0.0').
// Returns a static literal (zero heap allocation).
pub fn (p UnicodeProfile) version() !string {
	match p {
		.u16_0 {
			return '16.0.0'
		}
		.u18_0 {
			return '18.0.0'
		}
		else {
			return errors.new_literal(err_invalid_policy, .invalid_input, 'unicode profile must not be unset')
		}
	}
}

// table_hash returns the canonical FIPS 180-4 SHA-256 digest of p's effective UCD tables.
// Zero heap allocations; .u16_0 and .u18_0 produce distinct immutable digests.
pub fn (p UnicodeProfile) table_hash() ![32]u8 {
	match p {
		.u16_0 {
			return ucd_u16_0_table_hash
		}
		.u18_0 {
			return ucd_u18_0_table_hash
		}
		else {
			return errors.new_literal(err_invalid_policy, .invalid_input, 'unicode profile must not be unset')
		}
	}
}

// table_hash_hex returns the 64-character lowercase hex SHA-256 digest of p's effective UCD tables.
// Returns a static literal (zero heap allocation).
pub fn (p UnicodeProfile) table_hash_hex() !string {
	match p {
		.u16_0 {
			return ucd_u16_0_table_hash_hex
		}
		.u18_0 {
			return ucd_u18_0_table_hash_hex
		}
		else {
			return errors.new_literal(err_invalid_policy, .invalid_input, 'unicode profile must not be unset')
		}
	}
}

// combining_class returns the Unicode Canonical_Combining_Class (0..254) of cp under profile p.
// Returns 0 for non-combining, unassigned, or out-of-range scalar values; fails closed on .unset.
pub fn (p UnicodeProfile) combining_class(cp u32) !int {
	p.validate()!
	if cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff) {
		return 0
	}
	return int(ucd_ccc_for(cp, p))
}

// is_combining_mark reports whether cp has Unicode General_Category in {Mn, Mc, Me} under profile p.
// Returns false for unassigned or out-of-range scalar values; fails closed on .unset.
pub fn (p UnicodeProfile) is_combining_mark(cp u32) !bool {
	p.validate()!
	if cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff) {
		return false
	}
	return ucd_is_combining_mark_for(cp, p)
}
