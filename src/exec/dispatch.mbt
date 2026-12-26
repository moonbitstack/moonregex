// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Program::try_linear(
  self : Program,
  chars : Array[Int32],
  pos : Int32,
  end : Int32,
  anchored_start : Bool,
  anchored_end : Bool,
  must_advance : Bool,
  dfa_cache_bytes : Int32,
) -> MatchResult? {
  let nfa = match self.nfa {
    Some(n) => n
    None => return None
  }
  if !anchored_start &&
    !anchored_end &&
    !must_advance &&
    self.ngroups == 0 &&
    self.dfa_ok &&
    self.prefilter.is_exact() {
    match self.prefilter.find_next(chars, pos, end) {
      None => return None
      Some(hit) =>
        return Some(simple_match(hit, hit + self.prefilter.exact_len))
    }
  }
  if self.dfa_ok && !must_advance {
    match (self.rev_nfa, self.classes) {
      (Some(rev), Some(cls)) =>
        match
          dfa_search(
            nfa,
            rev,
            cls,
            chars,
            pos,
            end,
            anchored_start~,
            anchored_end~,
            max_cache_bytes=dfa_cache_bytes,
            prefilter=self.prefilter,
          ) {
          NoMatch => return None
          Hit(start~, end=mend) =>
            if self.ngroups == 0 {
              return Some(simple_match(start, mend))
            } else {
              return pike_run(
                nfa,
                chars,
                start,
                mend,
                anchored_start=true,
                anchored_end=true,
              )
            }
          Fallback => ()
        }
      _ => ()
    }
  }
  if self.flags.reverse && !anchored_start {
    let rev = nfa.reverse()
    let seg_len = end - pos
    let rev_chars = Array::makei(seg_len, i => chars[end - 1 - i])
    match
      pike_run(
        rev,
        rev_chars,
        0,
        seg_len,
        anchored_start=anchored_end,
        anchored_end=false,
        must_advance~,
        posix=self.flags.posix,
      ) {
      None => return None
      Some(rm) => {
        let orig_start = end - rm.end
        let orig_end = end - rm.start
        if self.ngroups == 0 {
          return Some(simple_match(orig_start, orig_end))
        }
        return pike_run(
          nfa,
          chars,
          orig_start,
          orig_end,
          anchored_start=true,
          anchored_end=true,
        )
      }
    }
  }
  pike_run(
    nfa,
    chars,
    pos,
    end,
    anchored_start~,
    anchored_end~,
    must_advance~,
    posix=self.flags.posix,
    prefilter=self.prefilter,
  )
}

///|
fn Program::search_backtrack(
  self : Program,
  chars : Array[Int32],
  pos : Int32,
  end : Int32,
  limit : Int32,
  recursion_limit : Int32,
  must_advance : Bool,
  partial : Bool,
) -> MatchResult? raise @parse.Refused {
  let fz : Array[FuzzyOutcome?] = [None]
  let mat = Matcher::{
    program: self,
    chars,
    len: end,
    pos,
    limit: [limit],
    recurse_limit: [recursion_limit],
    steps: [0],
    recurse: [],
    marks: [],
    attempt: pos,
    must_advance: false,
    require_end: false,
    graphemes: None,
    partial,
    past_end: [0],
    scratch: [],
    call_depth: [0],
  }
  let mut best_match : (MatchResult, Int32)? = None
  let reverse = self.flags.reverse
  let mut p = if reverse { end } else { pos }
  while (if reverse { p >= pos } else { p <= end }) {
    if !reverse && !partial && best_match is None && self.prefilter.is_active() {
      match self.prefilter.find_next(chars, p, end) {
        None => break
        Some(jump) => p = jump
      }
    }
    let init = Array::make(2 * (self.ngroups + 1), -1)
    mat.recurse.clear()
    mat.marks.clear()
    fz[0] = None
    mat.past_end[0] = 0
    mat.attempt = p
    mat.must_advance = must_advance
    match mat.run(self.code, 0, p, init, [], fz) {
      Matched(saves~, history~, ..) => {
        let res = make_match(
          saves,
          self.ngroups,
          history,
          fz[0],
          mat.marks,
          partial=mat.past_end[0] > 0,
        )
        let cost = match fz[0] {
          Some(o) => o.cost
          None => 0
        }
        if self.flags.bestmatch {
          match best_match {
            None => best_match = Some((res, cost))
            Some((_, prev_cost)) =>
              if cost < prev_cost {
                best_match = Some((res, cost))
              }
          }
          if cost == 0 {
            return Some(res)
          }
          p = if reverse { p - 1 } else { p + 1 }
        } else {
          return Some(res)
        }
      }
      Accepted(start~, end=aend) =>
        return Some(accept_match(start, aend, self.ngroups, mat.marks))
      Committed => return best_match.map(pair => pair.0)
      Skipped(target~) => {
        let next_p = target + 1
        p = if next_p > p { next_p } else { p + 1 }
      }
      Failed | Pruned | ThenFailed => p = if reverse { p - 1 } else { p + 1 }
    }
  }
  best_match.map(pair => pair.0)
}

///|
/// Search left to right from `pos` to `endpos`, returning the leftmost match.
///
/// `endpos` is the end of the subject as far as matching is concerned, which is
/// what Python means by it: `$` sits there and a greedy repetition stops there.
pub fn Program::search(
  self : Program,
  text : String,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  must_advance~ : Bool = false,
  partial~ : Bool = false,
  mode~ : EngineMode = Auto,
  dfa_cache_bytes~ : Int32 = 2097152,
  recursion_limit~ : Int32 = 10000,
) -> MatchResult? raise @parse.Refused {
  let chars = to_code_points(text)
  let end = if endpos < 0 { chars.length() } else { endpos }
  self.search_codes(
    chars,
    pos~,
    end~,
    limit~,
    must_advance~,
    partial~,
    mode~,
    dfa_cache_bytes~,
    recursion_limit~,
  )
}

///|
/// Search over pre-decoded code points (used by lazy `finditer` and `bytes`).
pub fn Program::search_codes(
  self : Program,
  chars : Array[Int32],
  pos~ : Int32 = 0,
  end~ : Int32 = chars.length(),
  limit~ : Int32 = 10000000,
  must_advance~ : Bool = false,
  partial~ : Bool = false,
  mode~ : EngineMode = Auto,
  dfa_cache_bytes~ : Int32 = 2097152,
  recursion_limit~ : Int32 = 10000,
) -> MatchResult? raise @parse.Refused {
  if pos > end {
    return None
  }
  let use_linear = self.is_linear() &&
    !partial &&
    !(mode is Backtrack) &&
    !self.flags.bestmatch &&
    !self.flags.enhancematch
  if use_linear {
    return self.try_linear(
      chars, pos, end, false, false, must_advance, dfa_cache_bytes,
    )
  }
  self.search_backtrack(
    chars, pos, end, limit, recursion_limit, must_advance, partial,
  )
}

///|
/// Match only at `pos` (Python's `match`).
pub fn Program::prefix(
  self : Program,
  text : String,
  pos~ : Int32 = 0,
  limit~ : Int32 = 10000000,
  partial~ : Bool = false,
  mode~ : EngineMode = Auto,
  dfa_cache_bytes~ : Int32 = 2097152,
  recursion_limit~ : Int32 = 10000,
) -> MatchResult? raise @parse.Refused {
  let chars = to_code_points(text)
  self.prefix_codes(
    chars,
    pos~,
    limit~,
    partial~,
    mode~,
    dfa_cache_bytes~,
    recursion_limit~,
  )
}

///|
/// Prefix match over pre-decoded code points or bytes.
pub fn Program::prefix_codes(
  self : Program,
  chars : Array[Int32],
  pos~ : Int32 = 0,
  limit~ : Int32 = 10000000,
  partial~ : Bool = false,
  mode~ : EngineMode = Auto,
  dfa_cache_bytes~ : Int32 = 2097152,
  recursion_limit~ : Int32 = 10000,
) -> MatchResult? raise @parse.Refused {
  let end = chars.length()
  if pos > end {
    return None
  }
  let use_linear = self.is_linear() &&
    !partial &&
    !(mode is Backtrack) &&
    !self.flags.bestmatch &&
    !self.flags.enhancematch
  if use_linear {
    return self.try_linear(chars, pos, end, true, false, false, dfa_cache_bytes)
  }
  self.run_anchored_bt(chars, pos, end, false, limit, recursion_limit, partial)
}

///|
/// Match the whole region `pos..endpos` (Python's `full`).
pub fn Program::full(
  self : Program,
  text : String,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  partial~ : Bool = false,
  mode~ : EngineMode = Auto,
  dfa_cache_bytes~ : Int32 = 2097152,
  recursion_limit~ : Int32 = 10000,
) -> MatchResult? raise @parse.Refused {
  let chars = to_code_points(text)
  let end = if endpos < 0 { chars.length() } else { endpos }
  self.full_codes(
    chars,
    pos~,
    end~,
    limit~,
    partial~,
    mode~,
    dfa_cache_bytes~,
    recursion_limit~,
  )
}

///|
/// Full match over pre-decoded code points or bytes.
pub fn Program::full_codes(
  self : Program,
  chars : Array[Int32],
  pos~ : Int32 = 0,
  end~ : Int32 = chars.length(),
  limit~ : Int32 = 10000000,
  partial~ : Bool = false,
  mode~ : EngineMode = Auto,
  dfa_cache_bytes~ : Int32 = 2097152,
  recursion_limit~ : Int32 = 10000,
) -> MatchResult? raise @parse.Refused {
  if pos > end {
    return None
  }
  let use_linear = self.is_linear() &&
    !partial &&
    !(mode is Backtrack) &&
    !self.flags.bestmatch &&
    !self.flags.enhancematch
  if use_linear {
    return self.try_linear(chars, pos, end, true, true, false, dfa_cache_bytes)
  }
  self.run_anchored_bt(chars, pos, end, true, limit, recursion_limit, partial)
}
