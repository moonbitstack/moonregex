// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Zero-upfront-scan UTF-16 streaming DFA search for lazy `finditer`: reads
/// directly from `text` starting at UTF-16 offset `u_from` (corresponding to
/// code-point offset `cp_from`) and stops immediately upon finding the first
/// match without decoding the remainder of a multi-megabyte string.
pub fn Program::search_lazy_str(
  self : Program,
  text : String,
  u_from : Int32,
  cp_from : Int32,
  u_end : Int32,
  dfa_cache_bytes~ : Int32 = 2097152,
) -> (MatchResult, Int32, Int32)? {
  if !self.dfa_ok {
    return None
  }
  let (fwd_nfa, rev_nfa, classes) = match
    (self.nfa, self.rev_nfa, self.classes) {
    (Some(f), Some(r), Some(c)) => (f, r, c)
    _ => return None
  }
  let fwd = LazyDfa::new(
    fwd_nfa,
    classes,
    max_cache_bytes=dfa_cache_bytes,
    unanchored=true,
    prune_after_match=true,
  )
  let mut state = fwd.start_state
  let mut best_u : Int32 = -1
  let mut best_cp : Int32 = -1
  if fwd.accept[state] {
    best_u = u_from
    best_cp = cp_from
    if fwd.subsets[state].length() == 0 {
      return Some((simple_match(cp_from, cp_from), u_from, cp_from))
    }
  }
  let mut u = u_from
  let mut cp_pos = cp_from
  while u < u_end {
    let (code, width) = decode_utf16_at(text, u, u_end)
    let next = fwd.step(state, classes.classify(code))
    if next == DFA_UNKNOWN {
      return None
    }
    state = next
    u = u + width
    cp_pos = cp_pos + 1
    if state == DFA_DEAD {
      break
    }
    if fwd.accept[state] {
      best_u = u
      best_cp = cp_pos
      if fwd.subsets[state].length() == 0 {
        break
      }
    }
  }
  if best_u < 0 {
    return None
  }
  // Reverse DFA directly over UTF-16 slice [u_from..best_u) to find match start.
  let rev = LazyDfa::new(
    rev_nfa,
    classes,
    max_cache_bytes=dfa_cache_bytes,
    unanchored=false,
    prune_after_match=false,
  )
  let mut rstate = rev.start_state
  let mut start_u = best_u
  let mut start_cp = best_cp
  let mut cur_u = best_u
  let mut cur_cp = best_cp
  while cur_u > u_from {
    let (code, width) = decode_utf16_prev(text, cur_u, u_from)
    let next = rev.step(rstate, classes.classify(code))
    if next == DFA_UNKNOWN {
      return None
    }
    rstate = next
    if rstate == DFA_DEAD {
      break
    }
    cur_u = cur_u - width
    cur_cp = cur_cp - 1
    if rev.accept[rstate] {
      start_u = cur_u
      start_cp = cur_cp
    }
  }
  if self.ngroups == 0 {
    return Some((simple_match(start_cp, best_cp), best_u, best_cp))
  }
  // Extract exact group captures only on the tiny matched slice [start_u..best_u).
  let slice_codes : Array[Int32] = []
  let mut k = start_u
  while k < best_u {
    let (code, width) = decode_utf16_at(text, k, best_u)
    slice_codes.push(code)
    k = k + width
  }
  match
    pike_run(
      fwd_nfa,
      slice_codes,
      0,
      slice_codes.length(),
      anchored_start=true,
      anchored_end=true,
    ) {
    Some(m) => Some((shift_result(m, start_cp), best_u, best_cp))
    None => None
  }
}

///|
/// Whether `Program` supports zero-upfront-scan UTF-16 streaming search.
pub fn Program::supports_lazy_str(self : Program) -> Bool {
  self.dfa_ok && !self.flags.bestmatch && !self.flags.enhancematch
}

///|
fn decode_utf16_at(text : String, u : Int32, u_end : Int32) -> (Int32, Int32) {
  let c1 = text.at(u).to_int()
  if c1 >= 0xD800 && c1 <= 0xDBFF && u + 1 < u_end {
    let c2 = text.at(u + 1).to_int()
    if c2 >= 0xDC00 && c2 <= 0xDFFF {
      return (0x10000 + ((c1 - 0xD800) << 10) + (c2 - 0xDC00), 2)
    }
  }
  (c1, 1)
}

///|
fn decode_utf16_prev(text : String, u : Int32, u_min : Int32) -> (Int32, Int32) {
  let c2 = text.at(u - 1).to_int()
  if c2 >= 0xDC00 && c2 <= 0xDFFF && u - 2 >= u_min {
    let c1 = text.at(u - 2).to_int()
    if c1 >= 0xD800 && c1 <= 0xDBFF {
      return (0x10000 + ((c1 - 0xD800) << 10) + (c2 - 0xDC00), 2)
    }
  }
  (c2, 1)
}
