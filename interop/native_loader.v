module interop

import base.errors

const max_native_path_bytes = 4095
const max_symbol_name_bytes = 1023

// TrustBoundaryOptions configures native shared-library loading.
// acknowledge_untrusted_code_not_isolated must be true (loading executes native code
// inside the host process; this is an ABI boundary, not a sandbox).
pub struct TrustBoundaryOptions {
pub:
	acknowledge_untrusted_code_not_isolated bool
	expected_abi                            AbiVersion
	require_abi_symbol                      string
}

// ForeignHandle owns an opened native dynamic library handle.
// Single owner; call close() or destroy() idempotently.
pub struct ForeignHandle {
mut:
	handle voidptr
	open   bool
}

fn is_valid_utf8_no_nul(s string) (bool, bool) {
	mut i := 0
	for i < s.len {
		b0 := s[i]
		if b0 == 0 {
			return false, true
		}
		if b0 < 0x80 {
			i++
			continue
		}
		if b0 >= 0xc2 && b0 <= 0xdf {
			if i + 1 >= s.len {
				return false, false
			}
			b1 := s[i + 1]
			if (b1 & 0xc0) != 0x80 {
				return false, false
			}
			i += 2
		} else if b0 >= 0xe0 && b0 <= 0xef {
			if i + 2 >= s.len {
				return false, false
			}
			b1 := s[i + 1]
			b2 := s[i + 2]
			if (b1 & 0xc0) != 0x80 || (b2 & 0xc0) != 0x80 {
				return false, false
			}
			if b0 == 0xe0 && b1 < 0xa0 {
				return false, false
			}
			if b0 == 0xed && b1 >= 0xa0 {
				return false, false
			}
			i += 3
		} else if b0 >= 0xf0 && b0 <= 0xf4 {
			if i + 3 >= s.len {
				return false, false
			}
			b1 := s[i + 1]
			b2 := s[i + 2]
			b3 := s[i + 3]
			if (b1 & 0xc0) != 0x80 || (b2 & 0xc0) != 0x80 || (b3 & 0xc0) != 0x80 {
				return false, false
			}
			if b0 == 0xf0 && b1 < 0x90 {
				return false, false
			}
			if b0 == 0xf4 && b1 > 0x8f {
				return false, false
			}
			i += 4
		} else {
			return false, false
		}
	}
	return true, false
}

fn is_valid_ascii_symbol(name string) bool {
	if name == '' || name.len > max_symbol_name_bytes {
		return false
	}
	for i in 0 .. name.len {
		b := name[i]
		if b < 0x21 || b > 0x7e {
			return false
		}
	}
	return true
}

// load_native_trusted loads a native shared library after verifying explicit
// non-isolation acknowledgement, path validity, and optional ABI probe symbol.
pub fn load_native_trusted(path string, opts TrustBoundaryOptions) !ForeignHandle {
	if !opts.acknowledge_untrusted_code_not_isolated {
		return errors.new_literal(err_trust_not_acked, .invalid_input, 'native library loading requires acknowledge_untrusted_code_not_isolated = true')
	}
	if path == '' {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'library path must not be empty')
	}
	if path.len > max_native_path_bytes {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'library path exceeds max length')
	}
	valid_utf8, has_nul := is_valid_utf8_no_nul(path)
	if has_nul {
		return errors.new_literal(err_interior_nul, .invalid_input, 'library path contains interior NUL')
	}
	if !valid_utf8 {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'library path must be valid UTF-8')
	}
	if opts.require_abi_symbol != '' {
		if opts.expected_abi.major == 0 {
			return errors.new_literal(err_invalid_policy, .invalid_input, 'expected_abi major version must be > 0')
		}
		if !is_valid_ascii_symbol(opts.require_abi_symbol) {
			return errors.new_literal(err_invalid_policy, .invalid_input, 'invalid abi probe symbol name')
		}
	}
	mut path_buf := []u8{len: path.len + 1}
	defer {
		unsafe {
			path_buf.free()
		}
	}
	unsafe {
		vmemcpy(path_buf.data, path.str, path.len)
	}
	path_buf[path.len] = 0
	raw := C.codec_abi_dl_open(&char(path_buf.data))
	if raw == unsafe { nil } {
		return errors.new_literal(err_load_failed, .unavailable, 'failed to load native library')
	}
	mut handle := ForeignHandle{
		handle: raw
		open:   true
	}
	mut ok := false
	defer {
		if !ok {
			handle.destroy()
		}
	}
	if opts.require_abi_symbol != '' {
		sym := handle.resolve_symbol(opts.require_abi_symbol)!
		mut desc := C.CodecAbiDescriptor{}
		st := C.codec_abi_invoke_probe(sym, &desc)
		if st != 0 {
			return errors.new_literal(err_abi_incompatible, .conflict, 'abi probe returned non-zero status')
		}
		if desc.reserved != 0 {
			return errors.new_literal(err_abi_incompatible, .conflict, 'abi descriptor reserved field must be 0')
		}
		provider := AbiVersion{
			major:       desc.major
			minor:       desc.minor
			patch:       desc.patch
			layout_hash: desc.layout_hash
		}
		provider.check_compatible(opts.expected_abi)!
	}
	ok = true
	return handle
}

// is_open reports whether the library handle is currently open.
pub fn (h &ForeignHandle) is_open() bool {
	return h.open && h.handle != unsafe { nil }
}

// resolve_symbol resolves an exported C symbol by NUL-free ASCII name.
pub fn (h &ForeignHandle) resolve_symbol(name string) !voidptr {
	if !h.is_open() {
		return errors.new_literal(err_closed, .closed, 'foreign handle is closed')
	}
	if !is_valid_ascii_symbol(name) {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'invalid symbol name')
	}
	mut sym_buf := []u8{len: name.len + 1}
	defer {
		unsafe {
			sym_buf.free()
		}
	}
	unsafe {
		vmemcpy(sym_buf.data, name.str, name.len)
	}
	sym_buf[name.len] = 0
	sym := C.codec_abi_dl_sym(h.handle, &char(sym_buf.data))
	if sym == unsafe { nil } {
		return errors.new_literal(err_symbol_not_found, .not_found, 'symbol not found')
	}
	return sym
}

// close closes the dynamic library handle idempotently.
pub fn (mut h ForeignHandle) close() ! {
	if !h.open || h.handle == unsafe { nil } {
		h.open = false
		h.handle = unsafe { nil }
		return
	}
	raw := h.handle
	h.handle = unsafe { nil }
	h.open = false
	if C.codec_abi_dl_close(raw) != 0 {
		return errors.new_literal(err_load_failed, .unavailable, 'failed to close native library')
	}
}

// destroy closes the handle idempotently, ignoring teardown errors for defer use.
pub fn (mut h ForeignHandle) destroy() {
	h.close() or {
		errors.destroy_error_payload(err)
		unsafe {
			err.free()
		}
	}
}
