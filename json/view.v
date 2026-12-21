module json

import base.errors
import kernels.bytes
import math

struct TapeNode {
	kind        ValueKind
	start       int
	key_start   int
	key_end     int
	key_hash    u64
	key_has_esc bool
mut:
	end        int
	count      int
	skip_next  int
	superseded bool
}

struct ContainerFrame {
	node_idx  int
	is_object bool
mut:
	raw_members int
	active_len  int
	ht          []int
}

// JsonDocument owns the flat structural tape parsed from an input []u8 buffer.
// Single owner; call destroy() idempotently under -gc none.
// The input []u8 buffer must remain alive and immutable while JsonDocument or any JsonView is used.
pub struct JsonDocument {
	input     []u8
	tok_count int
mut:
	nodes       []TapeNode
	initialized bool
}

// JsonView is a 0-heap non-owning view into a JsonDocument and its input buffer.
pub struct JsonView {
	input       []u8
	nodes       []TapeNode
	idx         int
	initialized bool
}

fn next_unescaped_byte(input []u8, end int, pos int, buf_rem int, buf_val u32) (u8, int, int, u32, bool) {
	if buf_rem > 0 {
		b := u8(buf_val & 0xff)
		return b, pos, buf_rem - 1, buf_val >> 8, true
	}
	if pos >= end {
		return 0, pos, 0, 0, false
	}
	b := input[pos]
	if b != `\\` {
		return b, pos + 1, 0, 0, true
	}
	mut p := pos + 1
	esc := input[p]
	p++
	match esc {
		`"`, `\\`, `/` {
			return esc, p, 0, 0, true
		}
		`b` {
			return 0x08, p, 0, 0, true
		}
		`f` {
			return 0x0c, p, 0, 0, true
		}
		`n` {
			return 0x0a, p, 0, 0, true
		}
		`r` {
			return 0x0d, p, 0, 0, true
		}
		`t` {
			return 0x09, p, 0, 0, true
		}
		`u` {
			code := hex4_unchecked(input, p)
			p += 4
			mut cp := code
			if code >= 0xd800 && code <= 0xdbff {
				low := hex4_unchecked(input, p + 2)
				p += 6
				cp = u32(0x10000) + ((code - u32(0xd800)) << 10) + (low - u32(0xdc00))
			}
			if cp <= 0x7f {
				return u8(cp), p, 0, 0, true
			} else if cp <= 0x7ff {
				b0 := u8(0xc0 | (cp >> 6))
				b1 := u32(0x80 | (cp & 0x3f))
				return b0, p, 1, b1, true
			} else if cp <= 0xffff {
				b0 := u8(0xe0 | (cp >> 12))
				b1 := u32(0x80 | ((cp >> 6) & 0x3f))
				b2 := u32(0x80 | (cp & 0x3f))
				return b0, p, 2, b1 | (b2 << 8), true
			} else {
				b0 := u8(0xf0 | (cp >> 18))
				b1 := u32(0x80 | ((cp >> 12) & 0x3f))
				b2 := u32(0x80 | ((cp >> 6) & 0x3f))
				b3 := u32(0x80 | (cp & 0x3f))
				return b0, p, 3, b1 | (b2 << 8) | (b3 << 16), true
			}
		}
		else {
			return esc, p, 0, 0, true
		}
	}
}

@[inline]
fn hex4_unchecked(input []u8, pos int) u32 {
	mut val := u32(0)
	for i := 0; i < 4; i++ {
		val = (val << 4) | u32(hex_val(input[pos + i]))
	}
	return val
}

@[inline]
fn borrowed_subslice(input []u8, start int, end int) []u8 {
	if start >= end || input.len == 0 {
		return []u8{}
	}
	return unsafe { (&u8(input.data) + start).vbytes(end - start) }
}

fn has_backslash(input []u8, start int, end int) bool {
	if start >= end {
		return false
	}
	return bytes.find(borrowed_subslice(input, start, end), `\\`) != none
}

fn unescaped_equal(input []u8, ks1 int, ke1 int, ks2 int, ke2 int) bool {
	s1 := ks1 + 1
	e1 := ke1 - 1
	s2 := ks2 + 1
	e2 := ke2 - 1
	if !has_backslash(input, s1, e1) && !has_backslash(input, s2, e2) {
		return (e1 - s1) == (e2 - s2)
			&& bytes.equal_bytes(borrowed_subslice(input, s1, e1), borrowed_subslice(input, s2, e2))
	}
	mut p1 := s1
	mut r1 := 0
	mut v1 := u32(0)
	mut p2 := s2
	mut r2 := 0
	mut v2 := u32(0)
	for {
		b1, np1, nr1, nv1, ok1 := next_unescaped_byte(input, e1, p1, r1, v1)
		b2, np2, nr2, nv2, ok2 := next_unescaped_byte(input, e2, p2, r2, v2)
		if !ok1 || !ok2 {
			return ok1 == ok2
		}
		if b1 != b2 {
			return false
		}
		p1 = np1
		r1 = nr1
		v1 = nv1
		p2 = np2
		r2 = nr2
		v2 = nv2
	}
	return true
}

fn key_equals_unescaped(input []u8, ks int, ke int, key string) bool {
	s := ks + 1
	e := ke - 1
	if !has_backslash(input, s, e) {
		if (e - s) != key.len {
			return false
		}
		if key == '' {
			return true
		}
		return bytes.equal_bytes(borrowed_subslice(input, s, e), unsafe { key.str.vbytes(key.len) })
	}
	mut p := s
	mut r := 0
	mut v := u32(0)
	mut i := 0
	for {
		b, np, nr, nv, ok := next_unescaped_byte(input, e, p, r, v)
		if !ok {
			return i == key.len
		}
		if i >= key.len || b != key[i] {
			return false
		}
		p = np
		r = nr
		v = nv
		i++
	}
	return false
}

fn compare_unescaped_keys(input []u8, ks1 int, ke1 int, ks2 int, ke2 int) int {
	s1 := ks1 + 1
	e1 := ke1 - 1
	s2 := ks2 + 1
	e2 := ke2 - 1
	mut p1 := s1
	mut r1 := 0
	mut v1 := u32(0)
	mut p2 := s2
	mut r2 := 0
	mut v2 := u32(0)
	for {
		b1, np1, nr1, nv1, ok1 := next_unescaped_byte(input, e1, p1, r1, v1)
		b2, np2, nr2, nv2, ok2 := next_unescaped_byte(input, e2, p2, r2, v2)
		if !ok1 && !ok2 {
			return 0
		}
		if !ok1 {
			return -1
		}
		if !ok2 {
			return 1
		}
		if b1 < b2 {
			return -1
		}
		if b1 > b2 {
			return 1
		}
		p1 = np1
		r1 = nr1
		v1 = nv1
		p2 = np2
		r2 = nr2
		v2 = nv2
	}
	return 0
}

fn decoded_string_len(input []u8, s int, e int) int {
	if !has_backslash(input, s, e) {
		return e - s
	}
	mut p := s
	mut r := 0
	mut v := u32(0)
	mut n := 0
	for {
		_, np, nr, nv, ok := next_unescaped_byte(input, e, p, r, v)
		if !ok {
			break
		}
		p = np
		r = nr
		v = nv
		n++
	}
	return n
}

fn write_unescaped_into(input []u8, s int, e int, mut dst []u8, dst_off int) int {
	if !has_backslash(input, s, e) {
		n := e - s
		for i := 0; i < n; i++ {
			dst[dst_off + i] = input[s + i]
		}
		return n
	}
	mut p := s
	mut r := 0
	mut v := u32(0)
	mut n := 0
	for {
		b, np, nr, nv, ok := next_unescaped_byte(input, e, p, r, v)
		if !ok {
			break
		}
		dst[dst_off + n] = b
		p = np
		r = nr
		v = nv
		n++
	}
	return n
}

fn token_value_kind(k TokenKind) ValueKind {
	match k {
		.null_lit { return .null_val }
		.bool_true, .bool_false { return .bool_val }
		.number_lit { return .number_val }
		.string_lit { return .string_val }
		.array_start { return .array_val }
		.object_start { return .object_val }
		else { return .unset }
	}
}

fn fnv1a_unescaped_key_and_esc(input []u8, ks int, ke int) (u64, bool) {
	s := ks + 1
	e := ke - 1
	ptr := unsafe { &u8(input.data) }
	mut h := u64(14695981039346656037)
	prime := u64(1099511628211)
	for i := s; i < e; i++ {
		b := unsafe { ptr[i] }
		if b == `\\` {
			mut p := i
			mut r := 0
			mut v := u32(0)
			for {
				ub, np, nr, nv, ok := next_unescaped_byte(input, e, p, r, v)
				if !ok {
					break
				}
				h ^= u64(ub)
				h *= prime
				p = np
				r = nr
				v = nv
			}
			return h, true
		}
		h ^= u64(b)
		h *= prime
	}
	return h, false
}

@[inline]
fn keys_match_parsed(input []u8, ptr &u8, existing TapeNode, ks int, ke int, kh u64, has_esc bool) bool {
	if existing.key_hash != kh {
		return false
	}
	if !has_esc && !existing.key_has_esc {
		klen := ke - ks
		if (existing.key_end - existing.key_start) != klen {
			return false
		}
		if klen <= 2 {
			return true
		}
		return unsafe { C.memcmp(ptr + existing.key_start + 1, ptr + ks + 1, u64(klen - 2)) } == 0
	}
	return unescaped_equal(input, existing.key_start, existing.key_end, ks, ke)
}

fn push_tape_node(mut nodes []TapeNode, node TapeNode, max_nodes int) ! {
	if nodes.len == nodes.cap {
		max_alloc_cap := int((u64(max_int) - 31) / u64(sizeof(TapeNode)))
		mut limit_cap := max_nodes
		if limit_cap > max_alloc_cap {
			limit_cap = max_alloc_cap
		}
		if nodes.len >= limit_cap {
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'token count exceeds max_tokens')
		}
		mut new_cap := if nodes.cap == 0 {
			16
		} else if nodes.cap > limit_cap / 2 {
			limit_cap
		} else {
			nodes.cap * 2
		}
		if new_cap <= nodes.len {
			new_cap = nodes.len + 1
		}
		mut next := []TapeNode{cap: new_cap}
		if nodes.len > 0 {
			unsafe {
				C.memcpy(next.data, nodes.data, u64(nodes.len) * u64(sizeof(TapeNode)))
				next.len = nodes.len
			}
		}
		unsafe {
			old := nodes
			nodes = next
			if old.cap > 0 {
				old.free()
			}
		}
	}
	nodes << node
}

fn build_or_rehash_object_ht(nodes []TapeNode, mut f ContainerFrame, cur_idx int) ! {
	max_ht_cap := int((u64(max_int) - 31) / u64(sizeof(int)))
	if f.ht.len == 0 {
		new_cap := 32
		mut new_ht := []int{len: new_cap, init: -1}
		mask := new_cap - 1
		mut c := f.node_idx + 1
		for c < cur_idx {
			if !nodes[c].superseded {
				mut idx := int(nodes[c].key_hash & u64(mask))
				for new_ht[idx] != -1 {
					idx = (idx + 1) & mask
				}
				new_ht[idx] = c
			}
			c = nodes[c].skip_next
		}
		f.ht = new_ht
		return
	}
	if f.ht.len > max_ht_cap / 2 {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'object hash table capacity overflow')
	}
	new_cap := f.ht.len * 2
	mut new_ht := []int{len: new_cap, init: -1}
	mask := new_cap - 1
	for slot in f.ht {
		if slot < 0 {
			continue
		}
		mut idx := int(nodes[slot].key_hash & u64(mask))
		for new_ht[idx] != -1 {
			idx = (idx + 1) & mask
		}
		new_ht[idx] = slot
	}
	if f.ht.cap > 0 {
		unsafe { f.ht.free() }
	}
	f.ht = new_ht
}

// parse validates and builds a flat structural-index JsonDocument from input.
pub fn parse(input []u8, limits JsonLimits, dup_policy DuplicateKeyPolicy) !JsonDocument {
	if dup_policy == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'duplicate key policy cannot be unset')
	}
	mut tok_stream := new_tokenizer(input, limits)!
	mut init_cap := input.len / 6 + 16
	if init_cap > 4096 {
		init_cap = 4096
	}
	if init_cap > limits.max_tokens {
		init_cap = limits.max_tokens
	}
	max_alloc_cap := int((u64(max_int) - 31) / u64(sizeof(TapeNode)))
	if init_cap > max_alloc_cap {
		init_cap = max_alloc_cap
	}
	mut nodes := []TapeNode{cap: init_cap}
	mut frames := []ContainerFrame{cap: limits.max_depth + 1}
	mut ok := false
	defer {
		for mut f in frames {
			if f.ht.cap > 0 {
				unsafe { f.ht.free() }
			}
		}
		if frames.cap > 0 {
			unsafe { frames.free() }
		}
		if !ok && nodes.cap > 0 {
			unsafe { nodes.free() }
		}
	}

	ptr := unsafe { &u8(input.data) }
	mut tok_count := 0
	mut pending_ks := 0
	mut pending_ke := 0
	for {
		tok, has_more := tok_stream.next()!
		if !has_more {
			break
		}
		tok_count++
		if tok.kind == .key_name {
			pending_ks = tok.start
			pending_ke = tok.end
			continue
		}
		if tok.kind == .object_end || tok.kind == .array_end {
			mut f := frames.pop()
			if f.ht.cap > 0 {
				unsafe { f.ht.free() }
			}
			nodes[f.node_idx].end = tok.end
			nodes[f.node_idx].count = f.active_len
			nodes[f.node_idx].skip_next = nodes.len
			continue
		}

		cur_idx := nodes.len
		mut ks := 0
		mut ke := 0
		mut kh := u64(0)
		mut has_esc := false
		if frames.len > 0 {
			top_idx := frames.len - 1
			frames[top_idx].raw_members++
			if frames[top_idx].raw_members > limits.max_members {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'container member count exceeds max_members')
			}
			if frames[top_idx].is_object {
				ks = pending_ks
				ke = pending_ke
				kh, has_esc = fnv1a_unescaped_key_and_esc(input, ks, ke)
				// Zero-alloc inline duplicate check for small objects (<=8 members); promote to hash table on 9th member.
				if frames[top_idx].ht.len == 0 && frames[top_idx].raw_members <= 8 {
					mut c := frames[top_idx].node_idx + 1
					mut replaced := false
					for c < cur_idx {
						if !nodes[c].superseded
							&& keys_match_parsed(input, ptr, nodes[c], ks, ke, kh, has_esc) {
							if dup_policy == .reject {
								return errors.new_literal(err_duplicate_key, .conflict, 'duplicate object key')
							}
							nodes[c].superseded = true
							replaced = true
							break
						}
						c = nodes[c].skip_next
					}
					if !replaced {
						frames[top_idx].active_len++
					}
				} else {
					if frames[top_idx].ht.len == 0
						|| frames[top_idx].active_len * 2 >= frames[top_idx].ht.len {
						build_or_rehash_object_ht(nodes, mut frames[top_idx], cur_idx)!
					}
					mask := frames[top_idx].ht.len - 1
					mut slot_idx := int(kh & u64(mask))
					mut replaced := false
					for frames[top_idx].ht[slot_idx] != -1 {
						existing := frames[top_idx].ht[slot_idx]
						if keys_match_parsed(input, ptr, nodes[existing], ks, ke, kh, has_esc) {
							if dup_policy == .reject {
								return errors.new_literal(err_duplicate_key, .conflict, 'duplicate object key')
							}
							nodes[existing].superseded = true
							frames[top_idx].ht[slot_idx] = cur_idx
							replaced = true
							break
						}
						slot_idx = (slot_idx + 1) & mask
					}
					if !replaced {
						frames[top_idx].ht[slot_idx] = cur_idx
						frames[top_idx].active_len++
					}
				}
			} else {
				frames[top_idx].active_len++
			}
		}

		vk := token_value_kind(tok.kind)
		is_container := tok.kind == .object_start || tok.kind == .array_start
		push_tape_node(mut nodes, TapeNode{
			kind:        vk
			start:       tok.start
			end:         tok.end
			key_start:   ks
			key_end:     ke
			key_hash:    kh
			key_has_esc: has_esc
			skip_next:   if is_container { 0 } else { cur_idx + 1 }
		}, limits.max_tokens)!
		if is_container {
			frames << ContainerFrame{
				node_idx:  cur_idx
				is_object: tok.kind == .object_start
			}
		}
	}

	ok = true
	return JsonDocument{
		input:       input
		tok_count:   tok_count
		nodes:       nodes
		initialized: true
	}
}

// is_valid reports whether d is initialized.
pub fn (d &JsonDocument) is_valid() bool {
	return d.initialized && d.nodes.len > 0
}

// token_count returns the number of lexical tokens in d.
pub fn (d &JsonDocument) token_count() int {
	return d.tok_count
}

// root returns a non-owning JsonView of the root JSON value.
pub fn (d &JsonDocument) root() !JsonView {
	if !d.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json document')
	}
	return JsonView{
		input:       d.input
		nodes:       d.nodes
		idx:         0
		initialized: true
	}
}

// root_view returns a non-owning JsonView of the root JSON value using a value
// receiver. Unlike root(), it avoids taking `&d` at the call site, preventing
// V 0.5.3 escape-analysis memdup promotion when the returned view flows into
// `return helper(v)` alongside `defer { d.destroy() }` under `-gc none`.
// The returned view borrows d.input and d.nodes; keep d and the input buffer
// alive and immutable while the view is used.
pub fn (d JsonDocument) root_view() !JsonView {
	if !d.initialized || d.nodes.len == 0 {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json document')
	}
	return JsonView{
		input:       d.input
		nodes:       d.nodes
		idx:         0
		initialized: true
	}
}

// destroy releases owned tape storage idempotently under -gc none.
pub fn (mut d JsonDocument) destroy() {
	if d.nodes.cap > 0 {
		unsafe { d.nodes.free() }
	}
	d = JsonDocument{}
}

// is_valid reports whether v points to a valid initialized document node.
pub fn (v JsonView) is_valid() bool {
	return v.initialized && v.idx >= 0 && v.idx < v.nodes.len
}

// kind returns the ValueKind of v (or .unset if invalid).
pub fn (v JsonView) kind() ValueKind {
	if !v.is_valid() {
		return .unset
	}
	return v.nodes[v.idx].kind
}

// len returns the member/element count for objects/arrays, or 0 otherwise.
pub fn (v JsonView) len() int {
	if !v.is_valid() {
		return 0
	}
	node := v.nodes[v.idx]
	if node.kind == .object_val || node.kind == .array_val {
		return node.count
	}
	return 0
}

// get looks up an object member by decoded UTF-8 key in O(members) time,
// skipping each nested sibling subtree in O(1) via the structural tape.
pub fn (v JsonView) get(key string) ?JsonView {
	if !v.is_valid() {
		return none
	}
	parent := v.nodes[v.idx]
	if parent.kind != .object_val {
		return none
	}
	mut c := v.idx + 1
	for c < parent.skip_next {
		node := v.nodes[c]
		if !node.superseded {
			matched := if !node.key_has_esc {
				klen := node.key_end - node.key_start - 2
				klen == key.len && (klen == 0
					|| unsafe { C.memcmp(&u8(v.input.data) + node.key_start + 1, key.str, u64(klen)) } == 0)
			} else {
				key_equals_unescaped(v.input, node.key_start, node.key_end, key)
			}
			if matched {
				return JsonView{
					input:       v.input
					nodes:       v.nodes
					idx:         c
					initialized: true
				}
			}
		}
		c = node.skip_next
	}
	return none
}

// at returns the element at index in an array in O(1) per sibling.
pub fn (v JsonView) at(index int) ?JsonView {
	if !v.is_valid() || index < 0 {
		return none
	}
	parent := v.nodes[v.idx]
	if parent.kind != .array_val || index >= parent.count {
		return none
	}
	mut c := v.idx + 1
	mut i := 0
	for c < parent.skip_next {
		if i == index {
			return JsonView{
				input:       v.input
				nodes:       v.nodes
				idx:         c
				initialized: true
			}
		}
		c = v.nodes[c].skip_next
		i++
	}
	return none
}

// as_bool returns the boolean value or err_type_mismatch.
pub fn (v JsonView) as_bool() !bool {
	if !v.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json view')
	}
	node := v.nodes[v.idx]
	if node.kind != .bool_val {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'expected json boolean')
	}
	return v.input[node.start] == `t`
}

// as_i64 parses an exact signed 64-bit integer without routing through f64.
pub fn (v JsonView) as_i64() !i64 {
	if !v.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json view')
	}
	node := v.nodes[v.idx]
	if node.kind != .number_val {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'expected json number')
	}
	mut p := node.start
	mut neg := false
	if v.input[p] == `-` {
		neg = true
		p++
	}
	if p >= node.end {
		return errors.new_literal(err_invalid_number, .corrupt, 'invalid integer')
	}
	limit := if neg { u64(9223372036854775808) } else { u64(9223372036854775807) }
	mut acc := u64(0)
	for p < node.end {
		b := v.input[p]
		if !is_ascii_digit(b) {
			return errors.new_literal(err_invalid_number, .corrupt, 'non-integer number syntax')
		}
		d := u64(b - `0`)
		if acc > (limit - d) / 10 {
			return errors.new_literal(err_invalid_number, .corrupt, 'i64 overflow')
		}
		acc = acc * 10 + d
		p++
	}
	if neg {
		if acc == u64(9223372036854775808) {
			return i64(-9223372036854775807 - 1)
		}
		return -i64(acc)
	}
	return i64(acc)
}

// as_u64 parses an exact unsigned 64-bit integer without routing through f64.
pub fn (v JsonView) as_u64() !u64 {
	if !v.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json view')
	}
	node := v.nodes[v.idx]
	if node.kind != .number_val {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'expected json number')
	}
	if v.input[node.start] == `-` {
		return errors.new_literal(err_invalid_number, .corrupt, 'negative number for u64')
	}
	mut acc := u64(0)
	max_u := u64(18446744073709551615)
	for p := node.start; p < node.end; p++ {
		b := v.input[p]
		if !is_ascii_digit(b) {
			return errors.new_literal(err_invalid_number, .corrupt, 'non-integer number syntax')
		}
		d := u64(b - `0`)
		if acc > (max_u - d) / 10 {
			return errors.new_literal(err_invalid_number, .corrupt, 'u64 overflow')
		}
		acc = acc * 10 + d
	}
	return acc
}

// as_f64 parses a finite bit-exact IEEE 754 float64 (round-to-nearest-ties-to-even),
// rejecting Inf/NaN overflow with err_non_finite_float.
pub fn (v JsonView) as_f64() !f64 {
	if !v.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json view')
	}
	node := v.nodes[v.idx]
	if node.kind != .number_val {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'expected json number')
	}
	return parse_json_f64(unsafe { &u8(v.input.data) + node.start }, node.end - node.start)
}

// raw_bytes returns a borrowed slice of the raw JSON token bytes in the input buffer.
pub fn (v JsonView) raw_bytes() ![]u8 {
	if !v.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json view')
	}
	node := v.nodes[v.idx]
	return borrowed_subslice(v.input, node.start, node.end)
}

// unescape_string_into decodes a JSON string value into dst, returning the number of bytes written.
pub fn (v JsonView) unescape_string_into(mut dst []u8) !int {
	if !v.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json view')
	}
	node := v.nodes[v.idx]
	if node.kind != .string_val {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'expected json string')
	}
	s := node.start + 1
	e := node.end - 1
	n := decoded_string_len(v.input, s, e)
	if n > dst.len {
		return errors.new_literal(err_buffer_too_small, .limit_exceeded, 'destination buffer too small')
	}
	return write_unescaped_into(v.input, s, e, mut dst, 0)
}

// as_string returns a newly allocated, caller-owned UTF-8 string decoded from a JSON string value.
pub fn (v JsonView) as_string() !string {
	if !v.is_valid() {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json view')
	}
	node := v.nodes[v.idx]
	if node.kind != .string_val {
		return errors.new_literal(err_type_mismatch, .invalid_input, 'expected json string')
	}
	s := node.start + 1
	e := node.end - 1
	n := decoded_string_len(v.input, s, e)
	if n == 0 {
		return ''
	}
	mut raw := unsafe { malloc_noscan(n + 1) }
	mut dst := unsafe { raw.vbytes(n) }
	_ = write_unescaped_into(v.input, s, e, mut dst, 0)
	unsafe {
		raw[n] = 0
	}
	return unsafe { tos(raw, n) }
}

// decode decodes a JSON object into struct T with strict type checking and no implicit coercion.
// On error, any already-allocated string fields are freed before returning.
pub fn decode[T](input []u8, limits JsonLimits, dup_policy DuplicateKeyPolicy, unknown UnknownFieldPolicy) !T {
	if unknown == .unset {
		return errors.new_literal(err_invalid_policy, .invalid_input, 'unknown field policy cannot be unset')
	}
	doc := parse(input, limits, dup_policy)!
	if !doc.initialized || doc.nodes.len == 0 {
		if doc.nodes.cap > 0 {
			unsafe {
				mut nodes := doc.nodes
				nodes.free()
			}
		}
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized json document')
	}
	root := JsonView{
		input:       doc.input
		nodes:       doc.nodes
		idx:         0
		initialized: true
	}
	if root.kind() != .object_val {
		if doc.nodes.cap > 0 {
			unsafe {
				mut nodes := doc.nodes
				nodes.free()
			}
		}
		return errors.new_literal(err_type_mismatch, .invalid_input, 'expected json object for struct decode')
	}
	if unknown == .reject {
		parent := root.nodes[root.idx]
		mut c := root.idx + 1
		for c < parent.skip_next {
			node := root.nodes[c]
			if !node.superseded {
				mut matched := false
				$for f in T.fields {
					if key_equals_unescaped(root.input, node.key_start, node.key_end, f.name) {
						matched = true
					}
				}
				if !matched {
					if doc.nodes.cap > 0 {
						unsafe {
							mut nodes := doc.nodes
							nodes.free()
						}
					}
					return errors.new_literal(err_type_mismatch, .invalid_input, 'unknown json field rejected')
				}
			}
			c = node.skip_next
		}
	}
	mut res := T{}
	mut has_err := false
	mut decode_err := error_sentinel
	for _ in 0 .. 1 {
		$for f in T.fields {
			fv := root.get(f.name) or {
				has_err = true
				decode_err = errors.new_literal(err_type_mismatch, .invalid_input, 'missing required field')
				break
			}
			$if f.typ is bool {
				res.$(f.name) = fv.as_bool() or {
					has_err = true
					decode_err = err
					break
				}
			} $else $if f.typ is i8 {
				val := fv.as_i64() or {
					has_err = true
					decode_err = err
					break
				}
				if val < -128 || val > 127 {
					has_err = true
					decode_err = errors.new_literal(err_invalid_number, .corrupt, 'i8 overflow')
					break
				}
				res.$(f.name) = i8(val)
			} $else $if f.typ is i16 {
				val := fv.as_i64() or {
					has_err = true
					decode_err = err
					break
				}
				if val < -32768 || val > 32767 {
					has_err = true
					decode_err = errors.new_literal(err_invalid_number, .corrupt, 'i16 overflow')
					break
				}
				res.$(f.name) = i16(val)
			} $else $if f.typ is i32 {
				val := fv.as_i64() or {
					has_err = true
					decode_err = err
					break
				}
				if val < -2147483648 || val > 2147483647 {
					has_err = true
					decode_err = errors.new_literal(err_invalid_number, .corrupt, 'i32 overflow')
					break
				}
				res.$(f.name) = i32(val)
			} $else $if f.typ is i64 {
				res.$(f.name) = fv.as_i64() or {
					has_err = true
					decode_err = err
					break
				}
			} $else $if f.typ is int {
				val := fv.as_i64() or {
					has_err = true
					decode_err = err
					break
				}
				if val < -2147483648 || val > 2147483647 {
					has_err = true
					decode_err = errors.new_literal(err_invalid_number, .corrupt, 'int overflow')
					break
				}
				res.$(f.name) = int(val)
			} $else $if f.typ is u8 {
				val := fv.as_u64() or {
					has_err = true
					decode_err = err
					break
				}
				if val > 255 {
					has_err = true
					decode_err = errors.new_literal(err_invalid_number, .corrupt, 'u8 overflow')
					break
				}
				res.$(f.name) = u8(val)
			} $else $if f.typ is u16 {
				val := fv.as_u64() or {
					has_err = true
					decode_err = err
					break
				}
				if val > 65535 {
					has_err = true
					decode_err = errors.new_literal(err_invalid_number, .corrupt, 'u16 overflow')
					break
				}
				res.$(f.name) = u16(val)
			} $else $if f.typ is u32 {
				val := fv.as_u64() or {
					has_err = true
					decode_err = err
					break
				}
				if val > 4294967295 {
					has_err = true
					decode_err = errors.new_literal(err_invalid_number, .corrupt, 'u32 overflow')
					break
				}
				res.$(f.name) = u32(val)
			} $else $if f.typ is u64 {
				res.$(f.name) = fv.as_u64() or {
					has_err = true
					decode_err = err
					break
				}
			} $else $if f.typ is f32 {
				val := fv.as_f64() or {
					has_err = true
					decode_err = err
					break
				}
				f32_val := f32(val)
				if math.is_nan(f64(f32_val)) || math.is_inf(f64(f32_val), 0) {
					has_err = true
					decode_err = errors.new_literal(err_non_finite_float, .invalid_input, 'f32 overflow')
					break
				}
				res.$(f.name) = f32_val
			} $else $if f.typ is f64 {
				res.$(f.name) = fv.as_f64() or {
					has_err = true
					decode_err = err
					break
				}
			} $else $if f.typ is string {
				res.$(f.name) = fv.as_string() or {
					has_err = true
					decode_err = err
					break
				}
			} $else {
				has_err = true
				decode_err = errors.new_literal(err_type_mismatch, .invalid_input, 'unsupported struct field type')
				break
			}
		}
	}
	if doc.nodes.cap > 0 {
		unsafe {
			mut nodes := doc.nodes
			nodes.free()
		}
	}
	if has_err {
		$for f in T.fields {
			$if f.typ is string {
				if res.$(f.name).len > 0 {
					unsafe { res.$(f.name).free() }
				}
			}
		}
		return decode_err
	}
	return res
}
