module compress

import base.errors

// Limits enforces anti-decompression-bomb ceilings on input size, output size,
// expansion ratio, memory usage, and dictionary size.
// Zero value Limits{} fails closed with err_invalid_limits.
pub struct Limits {
pub:
	max_input_bytes       u64
	max_output_bytes      u64
	max_expansion_ratio   u32
	min_ratio_check_bytes u64
	max_memory_bytes      u64
	max_dictionary_bytes  u64
}

// validate verifies that all limit fields are explicitly configured and consistent.
pub fn (l Limits) validate() ! {
	if l.max_input_bytes == 0 || l.max_output_bytes == 0 || l.max_expansion_ratio == 0
		|| l.max_memory_bytes == 0 || l.max_dictionary_bytes == 0 {
		return errors.new_literal(err_invalid_limits, .invalid_input, 'compression limits must have positive bounds')
	}
	if l.max_output_bytes > l.max_memory_bytes {
		return errors.new_literal(err_invalid_limits, .invalid_input, 'max_output_bytes exceeds max_memory_bytes')
	}
	if l.min_ratio_check_bytes > l.max_output_bytes {
		return errors.new_literal(err_invalid_limits, .invalid_input, 'min_ratio_check_bytes exceeds max_output_bytes')
	}
	if l.max_dictionary_bytes > 65536 {
		return errors.new_literal(err_invalid_limits, .invalid_input, 'max_dictionary_bytes exceeds 65536')
	}
}

// check enforces input, output, zero-input-output, and expansion ratio bounds
// incrementally using cumulative consumed input bytes and prospective output bytes.
pub fn (l Limits) check(consumed_input_bytes u64, prospective_output_bytes u64) ! {
	if consumed_input_bytes > l.max_input_bytes {
		return errors.new_literal(err_input_too_large, .limit_exceeded, 'compressed input exceeds max_input_bytes')
	}
	if prospective_output_bytes > l.max_output_bytes {
		return errors.new_literal(err_output_too_large, .limit_exceeded, 'decompressed output exceeds max_output_bytes')
	}
	if consumed_input_bytes == 0 && prospective_output_bytes > 0 {
		return errors.new_literal(err_corrupt_stream, .corrupt, 'output produced with zero consumed input')
	}
	output_bytes := prospective_output_bytes
	if output_bytes >= l.min_ratio_check_bytes && output_bytes > 0 {
		ratio := u64(l.max_expansion_ratio)
		max_by_ratio := if consumed_input_bytes > max_u64 / ratio {
			max_u64
		} else {
			consumed_input_bytes * ratio
		}
		if output_bytes > max_by_ratio {
			return errors.new_literal(err_ratio_exceeded, .limit_exceeded, 'decompression expansion ratio exceeded')
		}
	}
}
