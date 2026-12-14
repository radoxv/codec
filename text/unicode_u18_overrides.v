// Generated from official Unicode 18.0.0 UCD delta over frozen Unicode 16.0.0 base tables:
// - UnicodeData.txt, DerivedNormalizationProps.txt, DerivedCoreProperties.txt
// - GraphemeBreakProperty.txt, emoji-data.txt (Unicode 18.0.0)
// Sorted, strictly non-overlapping override tables with explicit negative entries
// (range bit 0: 1 = add, 0 = remove; CCC byte 0 = remove; decomp meta len 0 = remove)
// and a profile-specific U18 compatibility decomposition pool.
// Unchanged properties in 18.0.0 vs 16.0.0 (canon, comp, control, hangul_l/v/t,
// NFD_QC, NFC_QC) delegate directly to the frozen U16 base tables.
module text

const ucd_u18_ccc_overrides = [
	u32(0x5c80a),
	u32(0x5c915),
	u32(0x1acfe6),
	u32(0x1ad0e6),
	u32(0x1ad1e6),
	u32(0x1ad2e6),
	u32(0x1ad3e6),
	u32(0x1ad4e6),
	u32(0x1ad5e6),
	u32(0x1ad6e6),
	u32(0x1ad7e6),
	u32(0x1ad8e6),
	u32(0x1ad9e6),
	u32(0x1adae6),
	u32(0x1adbe6),
	u32(0x1adce6),
	u32(0x1adddc),
	u32(0x1adee6),
	u32(0x1adfe6),
	u32(0x1ae0e6),
	u32(0x1ae1e6),
	u32(0x1ae2e6),
	u32(0x1ae3e6),
	u32(0x1ae4e6),
	u32(0x1ae5e6),
	u32(0x1ae6dc),
	u32(0x1ae7e6),
	u32(0x1ae8e6),
	u32(0x1ae9e6),
	u32(0x1aeae6),
	u32(0x1aebea),
	u32(0x1aece6),
	u32(0x1aede6),
	u32(0x1aeedc),
	u32(0x1aefdc),
	u32(0x1af0e6),
	u32(0x10ecbe6),
	u32(0x10eccdc),
	u32(0x10ecddc),
	u32(0x10ecee6),
	u32(0x10ecfe6),
	u32(0x10ef0dc),
	u32(0x10ef1dc),
	u32(0x10ef2dc),
	u32(0x10ef3e6),
	u32(0x10ef4dc),
	u32(0x10ef5e6),
	u32(0x10ef6dc),
	u32(0x10ef7e6),
	u32(0x10ef8e6),
	u32(0x10ef9e6),
	u32(0x10efadc),
	u32(0x10efbdc),
	u32(0x1d127dc),
	u32(0x1d128dc),
	u32(0x1d250d8),
	u32(0x1d251d8),
	u32(0x1d252d8),
	u32(0x1d25b01),
	u32(0x1d25c01),
	u32(0x1d25fd8),
	u32(0x1d280d8),
	u32(0x1d281d8),
	u32(0x1e6e3e6),
	u32(0x1e6e6e6),
	u32(0x1e6eee6),
	u32(0x1e6efe6),
	u32(0x1e6f5e6),
]!

const ucd_u18_compat_keys = [
	u32(0x558),
	u32(0x58b),
	u32(0x58c),
	u32(0x209d),
	u32(0x209e),
	u32(0x209f),
	u32(0xa7f1),
	u32(0x107bb),
	u32(0x107bc),
	u32(0x107bd),
	u32(0x107be),
	u32(0x107bf),
	u32(0x1b123),
	u32(0x1b124),
	u32(0x1b125),
	u32(0x1b126),
	u32(0x1d6a6),
	u32(0x1df95),
	u32(0x1dfcd),
	u32(0x1dfce),
	u32(0x1dfcf),
	u32(0x1dfd0),
	u32(0x1dfd1),
	u32(0x1dfd2),
	u32(0x1dfd3),
	u32(0x1dfd4),
	u32(0x1dfd5),
	u32(0x1dfd6),
	u32(0x1dfd7),
	u32(0x1dfd8),
	u32(0x1dfd9),
	u32(0x1dfda),
	u32(0x1dfdb),
	u32(0x1dfdc),
	u32(0x1dfdd),
	u32(0x1dfde),
	u32(0x1dfdf),
	u32(0x1dfe0),
	u32(0x1dfe1),
	u32(0x1dfe2),
	u32(0x1dfe3),
	u32(0x1dfe4),
	u32(0x1dfe5),
	u32(0x1dfe6),
	u32(0x1dfe7),
	u32(0x1dfe8),
	u32(0x1dfe9),
	u32(0x1dfea),
	u32(0x1dfeb),
	u32(0x1dfec),
	u32(0x1dfed),
	u32(0x1dfee),
	u32(0x1dfef),
	u32(0x1dff0),
	u32(0x1dff1),
	u32(0x1dff2),
	u32(0x1dff3),
	u32(0x1dff4),
	u32(0x1dff5),
	u32(0x1dff6),
	u32(0x1dff7),
	u32(0x1dff8),
	u32(0x1dff9),
	u32(0x1dffa),
	u32(0x1dffb),
	u32(0x1dffc),
	u32(0x1dffd),
	u32(0x1dffe),
	u32(0x1dfff),
]!

const ucd_u18_compat_meta = [
	u32(0x1),
	u32(0x101),
	u32(0x201),
	u32(0x301),
	u32(0x401),
	u32(0x501),
	u32(0x601),
	u32(0x701),
	u32(0x801),
	u32(0x901),
	u32(0xa01),
	u32(0xb01),
	u32(0xc02),
	u32(0xe02),
	u32(0x1002),
	u32(0x1202),
	u32(0x1401),
	u32(0x1501),
	u32(0x1601),
	u32(0x1701),
	u32(0x1801),
	u32(0x1901),
	u32(0x1a01),
	u32(0x1b01),
	u32(0x1c01),
	u32(0x1d01),
	u32(0x1e01),
	u32(0x1f01),
	u32(0x2001),
	u32(0x2101),
	u32(0x2201),
	u32(0x2301),
	u32(0x2401),
	u32(0x2501),
	u32(0x2601),
	u32(0x2701),
	u32(0x2801),
	u32(0x2901),
	u32(0x2a01),
	u32(0x2b01),
	u32(0x2c01),
	u32(0x2d01),
	u32(0x2e01),
	u32(0x2f01),
	u32(0x3001),
	u32(0x3101),
	u32(0x3201),
	u32(0x3301),
	u32(0x3401),
	u32(0x3501),
	u32(0x3601),
	u32(0x3701),
	u32(0x3801),
	u32(0x3901),
	u32(0x3a01),
	u32(0x3b01),
	u32(0x3c01),
	u32(0x3d01),
	u32(0x3e01),
	u32(0x3f01),
	u32(0x4001),
	u32(0x4101),
	u32(0x4201),
	u32(0x4301),
	u32(0x4401),
	u32(0x4501),
	u32(0x4601),
	u32(0x4701),
	u32(0x4801),
]!

const ucd_u18_compat_pool = [
	u32(0x567),
	u32(0x56b),
	u32(0x575),
	u32(0x77),
	u32(0x79),
	u32(0x7a),
	u32(0x53),
	u32(0x287),
	u32(0x296),
	u32(0x297),
	u32(0x29e),
	u32(0x1df0b),
	u32(0x3053),
	u32(0x3068),
	u32(0x30c8),
	u32(0x30ad),
	u32(0x30c8),
	u32(0x30c6),
	u32(0x30e8),
	u32(0x30ea),
	u32(0x1df95),
	u32(0xdf),
	u32(0x1df57),
	u32(0x1df58),
	u32(0x1df59),
	u32(0x263),
	u32(0x1d18),
	u32(0x180),
	u32(0x111),
	u32(0x1e5),
	u32(0x142),
	u32(0x19a),
	u32(0x1df50),
	u32(0x1df3e),
	u32(0x249),
	u32(0x1d7f),
	u32(0x1df3f),
	u32(0x19e),
	u32(0x27c),
	u32(0x238),
	u32(0x239),
	u32(0x1df2b),
	u32(0x1df19),
	u32(0x286),
	u32(0x1d98),
	u32(0x1df2c),
	u32(0x1df1c),
	u32(0x293),
	u32(0x1d9a),
	u32(0x1d05),
	u32(0x1d00),
	u32(0x1d07),
	u32(0x27f),
	u32(0x285),
	u32(0x2ae),
	u32(0x2af),
	u32(0x221),
	u32(0x234),
	u32(0x235),
	u32(0x236),
	u32(0x3c8),
	u32(0x3c9),
	u32(0x1d81),
	u32(0xa795),
	u32(0x1d87),
	u32(0x1d8a),
	u32(0x1d8e),
	u32(0x188),
	u32(0x199),
	u32(0x1a5),
	u32(0x2a0),
	u32(0x1ad),
	u32(0x1df09),
]!

const ucd_u18_extend_overrides = [
	u64(0x172000b93),
	u64(0x2d4c016a9),
	u64(0x6b3c035e1),
	u64(0x43b2c21d9f),
	u64(0x43bc021df7),
	u64(0x46d80236c1),
	u64(0x46d88236c9),
	u64(0x46d98236cd),
	u64(0x477c023be1),
	u64(0x7449c3a251),
	u64(0x749403a4a5),
	u64(0x7496c3a4b9),
	u64(0x7497c3a4bf),
	u64(0x74a003a503),
	u64(0x79b8c3cdc7),
	u64(0x79b983cdcd),
	u64(0x79bb83cddf),
	u64(0x79bd43cdeb),
]!

const ucd_u18_spacing_overrides = [
	u64(0x46d84236c3),
	u64(0x46d94236cb),
	u64(0x46d9c236cf),
]!

const ucd_u18_prepend_overrides = [
	u64(0x468e823474),
]!

const ucd_u18_ext_picto_overrides = [
	u64(0x8e2004710),
	u64(0x981404c0a),
	u64(0x981c04c1a),
	u64(0x983c04c20),
	u64(0x984804c24),
	u64(0x985804c2e),
	u64(0x986404c38),
	u64(0x987804c3e),
	u64(0x988404c42),
	u64(0x989004c4a),
	u64(0x989c04c52),
	u64(0x98ac04c5a),
	u64(0x98c004c6e),
	u64(0x98ec04c7e),
	u64(0x990404c82),
	u64(0x990c04c8e),
	u64(0x995004cbc),
	u64(0x998404cc4),
	u64(0x999004cc8),
	u64(0x999c04cce),
	u64(0x99a404cf4),
	u64(0x99f004cfa),
	u64(0x9a0004d0a),
	u64(0x9a4004d22),
	u64(0x9a6004d30),
	u64(0x9a6804d34),
	u64(0x9a7404d3e),
	u64(0x9a8804d4c),
	u64(0x9aa004d52),
	u64(0x9ab004d5e),
	u64(0x9ac804d78),
	u64(0x9afc04d86),
	u64(0x9b1804d8e),
	u64(0x9b2404d9a),
	u64(0x9b4004da0),
	u64(0x9b4804da4),
	u64(0x9b5404dd0),
	u64(0x9bac04dde),
	u64(0x9bd804dec),
	u64(0x9bec04df8),
	u64(0x9bf804e02),
	u64(0x9c0c04e08),
	u64(0x9c3804e1c),
	u64(0x9c4004e22),
	u64(0x9d9404ece),
	u64(0x7c0003e006),
	u64(0x7c0143e056),
	u64(0x7c0c03e126),
	u64(0x7c2803e15c),
	u64(0x7c2c43e17e),
	u64(0x7c3043e19c),
	u64(0x7c3443e1ea),
	u64(0x7c4343e21e),
	u64(0x7c4bc3e25e),
	u64(0x7c5b03e2de),
	u64(0x7c6b43e35c),
	u64(0x7c9803e4ca),
	u64(0x7cc883e646),
	u64(0x7ce503e72a),
	u64(0x7ce603e730),
	u64(0x7ce703e73a),
	u64(0x7cfc43e7e4),
	u64(0x7cfd83e7ec),
	u64(0x7d3f83e9fc),
	u64(0x7d5183ea90),
	u64(0x7d53c3ea9e),
	u64(0x7d5a03eadc),
	u64(0x7d5c43eae4),
	u64(0x7d5ec3eb0c),
	u64(0x7d6203eb12),
	u64(0x7d6383eb1e),
	u64(0x7d6443eb28),
	u64(0x7d65c3eb46),
	u64(0x7d6983eb4e),
	u64(0x7d6a43eb60),
	u64(0x7d6cc3eb76),
	u64(0x7d6f43eb82),
	u64(0x7d7143eba0),
	u64(0x7d7503ebb6),
	u64(0x7d77c3ebc0),
	u64(0x7d7883ebc4),
	u64(0x7d7903ebce),
	u64(0x7d7a43ebdc),
	u64(0x7d7c03ebe4),
	u64(0x7d7d03ebf2),
	u64(0x7db183ed94),
	u64(0x7db4c3eda8),
	u64(0x7db983edd0),
	u64(0x7dba83edd4),
	u64(0x7dbc43ede4),
	u64(0x7ddd03eefe),
	u64(0x7df543efb6),
	u64(0x7dfc43effe),
	u64(0x7e2c03f176),
	u64(0x7e3003f182),
	u64(0x7e3403f1b0),
	u64(0x7e8003f4ae),
	u64(0x7e9803f4da),
]!

const ucd_u18_incb_cons_overrides = [
	u64(0x400002055),
	u64(0x40fc0207f),
	u64(0x4140020ab),
	u64(0x4168020bb),
	u64(0x4184020c3),
	u64(0x4194020cd),
	u64(0x41b8020e1),
	u64(0x41d402103),
	u64(0x42380211d),
	u64(0x5e0002f67),
	u64(0x6880034a9),
	u64(0x6c2c03619),
	u64(0x6c4c03667),
	u64(0x6d1403699),
	u64(0x6e0c03741),
	u64(0x6eb80375f),
	u64(0x6eec0377b),
	u64(0x2a62415317),
	u64(0x2a63c15365),
	u64(0x2a780153c9),
	u64(0x2a79c153df),
	u64(0x2a7e8153fd),
	u64(0x2a980154df),
	u64(0x2a9c4154e7),
	u64(0x2a9e8154f5),
	u64(0x2a9f8154ff),
	u64(0x2ab80155d5),
	u64(0x2af00157b5),
	u64(0x4280021401),
	u64(0x4284021427),
	u64(0x428542142f),
	u64(0x428642146b),
	u64(0x4440c2224d),
	u64(0x4451022289),
	u64(0x4451c2228f),
	u64(0x44e0022713),
	u64(0x44e2c22717),
	u64(0x44e382271d),
	u64(0x44e402276b),
	u64(0x464002320d),
	u64(0x4642423213),
	u64(0x4643023227),
	u64(0x464542322d),
	u64(0x464602325f),
	u64(0x4680023401),
	u64(0x4682c23465),
	u64(0x46940234a1),
	u64(0x4697023507),
	u64(0x46c2823615),
	u64(0x477c423be3),
	u64(0x47c1023e21),
	u64(0x47c4823e67),
]!

const ucd_u18_incb_linker_overrides = [
	u64(0x40e402073),
	u64(0x5f4802fa5),
	u64(0x6980034c1),
	u64(0x6d1003689),
	u64(0x6eac03757),
	u64(0x73d4039ed),
	u64(0x2a70015381),
	u64(0x2abd8155ed),
	u64(0x428fc2147f),
	u64(0x444cc22267),
	u64(0x44f40227a1),
	u64(0x464f82327d),
	u64(0x468e823475),
	u64(0x4691c2348f),
	u64(0x46a6423533),
	u64(0x47d0823e85),
]!

const ucd_u18_incb_extend_overrides = [
	u64(0x172000b93),
	u64(0x2d4c016a9),
	u64(0x40e402072),
	u64(0x5f4802fa4),
	u64(0x6980034c0),
	u64(0x6b3c035e1),
	u64(0x6d1003688),
	u64(0x6eac03756),
	u64(0x2a70015380),
	u64(0x2abd8155ec),
	u64(0x428fc2147e),
	u64(0x43b2c21d9f),
	u64(0x43bc021df7),
	u64(0x444cc22266),
	u64(0x44f40227a0),
	u64(0x464f82327c),
	u64(0x4691c2348e),
	u64(0x46a6423532),
	u64(0x46d80236c1),
	u64(0x46d88236c9),
	u64(0x46d98236cd),
	u64(0x477c023be1),
	u64(0x47d0823e84),
	u64(0x7449c3a251),
	u64(0x749403a4a5),
	u64(0x7496c3a4b9),
	u64(0x7497c3a4bf),
	u64(0x74a003a503),
	u64(0x79b8c3cdc7),
	u64(0x79b983cdcd),
	u64(0x79bb83cddf),
	u64(0x79bd43cdeb),
]!

const ucd_u18_nfkd_qc_not_yes_overrides = [
	u64(0x156000ab1),
	u64(0x162c00b19),
	u64(0x82740413f),
	u64(0x29fc414fe3),
	u64(0x41eec20f7f),
	u64(0x6c48c3624d),
	u64(0x75a983ad4d),
	u64(0x77e543bf2b),
	u64(0x77f343bfff),
]!

const ucd_u18_nfkc_qc_not_yes_overrides = [
	u64(0x156000ab1),
	u64(0x162c00b19),
	u64(0x82740413f),
	u64(0x29fc414fe3),
	u64(0x41eec20f7f),
	u64(0x6c48c3624d),
	u64(0x75a983ad4d),
	u64(0x77e543bf2b),
	u64(0x77f343bfff),
]!

const ucd_u18_mark_overrides = [
	u64(0x172000b93),
	u64(0x2d4c016a9),
	u64(0x6b3c035e1),
	u64(0x43b2c21d9f),
	u64(0x43bc021df7),
	u64(0x46d80236cf),
	u64(0x477c023be1),
	u64(0x7449c3a251),
	u64(0x749403a4a5),
	u64(0x7496c3a4b9),
	u64(0x7497c3a4bf),
	u64(0x74a003a503),
	u64(0x79b8c3cdc7),
	u64(0x79b983cdcd),
	u64(0x79bb83cddf),
	u64(0x79bd43cdeb),
]!

// ucd_lookup_range_override searches a sorted, non-overlapping packed range override table
// where each entry is (start << 22) | (end << 1) | kind_bit (1 = add, 0 = remove).
// Returns 1 on explicit positive override, -1 on explicit negative override, 0 if absent.
fn ucd_lookup_range_override(ptr &u64, n int, cp u32) int {
	mut lo := 0
	mut hi := n - 1
	for lo <= hi {
		mid := lo + ((hi - lo) >> 1)
		v := unsafe { ptr[mid] }
		s := u32(v >> 22)
		e := u32((v >> 1) & 0x1fffff)
		if cp < s {
			if mid == 0 {
				return 0
			}
			hi = mid - 1
		} else if cp > e {
			lo = mid + 1
		} else {
			return if (v & 1) != 0 { 1 } else { -1 }
		}
	}
	return 0
}

@[inline]
fn ucd_range_for(base_ptr &u64, base_n int, ov_ptr &u64, ov_n int, cp u32, profile UnicodeProfile) bool {
	if profile == .u18_0 && ov_n > 0 {
		ov := ucd_lookup_range_override(ov_ptr, ov_n, cp)
		if ov != 0 {
			return ov > 0
		}
	}
	return ucd_in_ranges_fixed(base_ptr, base_n, cp)
}

fn ucd_ccc_for(cp u32, profile UnicodeProfile) u8 {
	if cp < 0x0300 {
		return 0
	}
	if profile == .u18_0 {
		mut lo := 0
		mut hi := ucd_u18_ccc_overrides.len - 1
		for lo <= hi {
			mid := lo + ((hi - lo) >> 1)
			v := ucd_u18_ccc_overrides[mid]
			k := v >> 8
			if cp < k {
				if mid == 0 {
					break
				}
				hi = mid - 1
			} else if cp > k {
				lo = mid + 1
			} else {
				return u8(v & 0xff)
			}
		}
	}
	return ucd_ccc(cp)
}

fn ucd_lookup_canon_decomp_for(cp u32, _ UnicodeProfile) (int, int) {
	if cp < 0x00c0 {
		return -1, 0
	}
	return ucd_lookup_canon_decomp(cp)
}

// ucd_lookup_compat_decomp_for returns (offset, length, from_u18_pool).
// Explicit negative overrides (meta length == 0) return (-1, 0, false) without falling back to U16.
fn ucd_lookup_compat_decomp_for(cp u32, profile UnicodeProfile) (int, int, bool) {
	if cp < 0x00a0 {
		return -1, 0, false
	}
	if profile == .u18_0 {
		mut lo := 0
		mut hi := ucd_u18_compat_keys.len - 1
		for lo <= hi {
			mid := lo + ((hi - lo) >> 1)
			k := ucd_u18_compat_keys[mid]
			if cp < k {
				if mid == 0 {
					break
				}
				hi = mid - 1
			} else if cp > k {
				lo = mid + 1
			} else {
				m := ucd_u18_compat_meta[mid]
				n := int(m & 0xff)
				if n == 0 {
					return -1, 0, false
				}
				return int(m >> 8), n, true
			}
		}
	}
	off, n := ucd_lookup_compat_decomp(cp)
	return off, n, false
}

fn ucd_compose_pair_for(a u32, b u32, _ UnicodeProfile) u32 {
	return ucd_compose_pair(a, b)
}

@[inline]
fn ucd_qc_is_yes(cp u32, form NormalizationForm, profile UnicodeProfile) bool {
	match form {
		.nfc {
			if cp < 0x0300 {
				return true
			}
			return !ucd_in_ranges_fixed(unsafe { &u64(&ucd_nfc_qc_not_yes_ranges[0]) },
				ucd_nfc_qc_not_yes_ranges.len, cp)
		}
		.nfd {
			if cp < 0x00c0 {
				return true
			}
			return !ucd_in_ranges_fixed(unsafe { &u64(&ucd_nfd_qc_not_yes_ranges[0]) },
				ucd_nfd_qc_not_yes_ranges.len, cp)
		}
		.nfkc {
			if cp < 0x00a0 {
				return true
			}
			return !ucd_range_for(unsafe { &u64(&ucd_nfkc_qc_not_yes_ranges[0]) },
				ucd_nfkc_qc_not_yes_ranges.len, unsafe { &u64(&ucd_u18_nfkc_qc_not_yes_overrides[0]) },
				ucd_u18_nfkc_qc_not_yes_overrides.len, cp, profile)
		}
		.nfkd {
			if cp < 0x00a0 {
				return true
			}
			return !ucd_range_for(unsafe { &u64(&ucd_nfkd_qc_not_yes_ranges[0]) },
				ucd_nfkd_qc_not_yes_ranges.len, unsafe { &u64(&ucd_u18_nfkd_qc_not_yes_overrides[0]) },
				ucd_u18_nfkd_qc_not_yes_overrides.len, cp, profile)
		}
		.unset {
			return false
		}
	}
}

fn ucd_is_extend_for(cp u32, profile UnicodeProfile) bool {
	if profile == .u18_0 {
		ov := ucd_lookup_range_override(unsafe { &u64(&ucd_u18_extend_overrides[0]) },
			ucd_u18_extend_overrides.len, cp)
		if ov != 0 {
			return ov > 0
		}
	}
	return ucd_is_extend(cp)
}

fn ucd_is_spacing_mark_for(cp u32, profile UnicodeProfile) bool {
	if profile == .u18_0 {
		ov := ucd_lookup_range_override(unsafe { &u64(&ucd_u18_spacing_overrides[0]) },
			ucd_u18_spacing_overrides.len, cp)
		if ov != 0 {
			return ov > 0
		}
	}
	return ucd_is_spacing_mark(cp)
}

fn ucd_is_control_for(cp u32, _ UnicodeProfile) bool {
	return ucd_is_control(cp)
}

fn ucd_is_prepend_for(cp u32, profile UnicodeProfile) bool {
	if profile == .u18_0 {
		ov := ucd_lookup_range_override(unsafe { &u64(&ucd_u18_prepend_overrides[0]) },
			ucd_u18_prepend_overrides.len, cp)
		if ov != 0 {
			return ov > 0
		}
	}
	return ucd_is_prepend(cp)
}

fn ucd_is_extended_pictographic_for(cp u32, profile UnicodeProfile) bool {
	if profile == .u18_0 {
		ov := ucd_lookup_range_override(unsafe { &u64(&ucd_u18_ext_picto_overrides[0]) },
			ucd_u18_ext_picto_overrides.len, cp)
		if ov != 0 {
			return ov > 0
		}
	}
	return ucd_is_extended_pictographic(cp)
}

fn ucd_is_incb_consonant_for(cp u32, profile UnicodeProfile) bool {
	if profile == .u18_0 {
		ov := ucd_lookup_range_override(unsafe { &u64(&ucd_u18_incb_cons_overrides[0]) },
			ucd_u18_incb_cons_overrides.len, cp)
		if ov != 0 {
			return ov > 0
		}
	}
	return ucd_is_incb_consonant(cp)
}

fn ucd_is_incb_linker_for(cp u32, profile UnicodeProfile) bool {
	if profile == .u18_0 {
		ov := ucd_lookup_range_override(unsafe { &u64(&ucd_u18_incb_linker_overrides[0]) },
			ucd_u18_incb_linker_overrides.len, cp)
		if ov != 0 {
			return ov > 0
		}
	}
	return ucd_is_incb_linker(cp)
}

fn ucd_is_incb_extend_for(cp u32, profile UnicodeProfile) bool {
	if profile == .u18_0 {
		ov := ucd_lookup_range_override(unsafe { &u64(&ucd_u18_incb_extend_overrides[0]) },
			ucd_u18_incb_extend_overrides.len, cp)
		if ov != 0 {
			return ov > 0
		}
	}
	return ucd_is_incb_extend(cp)
}

fn ucd_is_hangul_l_for(cp u32, _ UnicodeProfile) bool {
	return ucd_is_hangul_l(cp)
}

fn ucd_is_hangul_v_for(cp u32, _ UnicodeProfile) bool {
	return ucd_is_hangul_v(cp)
}

fn ucd_is_hangul_t_for(cp u32, _ UnicodeProfile) bool {
	return ucd_is_hangul_t(cp)
}

fn ucd_is_combining_mark_for(cp u32, profile UnicodeProfile) bool {
	if cp < 0x0300 {
		return false
	}
	return ucd_range_for(unsafe { &u64(&ucd_mark_ranges[0]) }, ucd_mark_ranges.len, unsafe { &u64(&ucd_u18_mark_overrides[0]) },
		ucd_u18_mark_overrides.len, cp, profile)
}
