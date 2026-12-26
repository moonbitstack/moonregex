// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Outcome of running the bounded-cache Lazy Hybrid DFA.
pub(all) enum DfaOutcome {
  Hit(start~ : Int32, end~ : Int32)
  NoMatch
  Fallback
}

///|
/// On-demand bounded-cache Lazy Hybrid DFA built over a `LinearNfa` and its
/// compressed alphabet `CharClasses`.
pub struct LazyDfa {
  nfa : LinearNfa
  classes : CharClasses
  max_cache_bytes : Int32
  stride : Int32
  state_bytes : Int32
  unanchored : Bool
  prune_after_match : Bool
  collect_all : Bool
  mut trans : Array[Int32]
  mut subsets : Array[Array[Int32]]
  mut accept : Array[Bool]
  mut match_ids : Array[Array[Int32]]
  mut key_map : Map[String, Int32]
  mut used_bytes : Int32
  mut flushes : Int32
  mut start_state : Int32
}

///|
const DFA_UNKNOWN : Int32 = 0

///|
const DFA_DEAD : Int32 = 1

///|
const DFA_MAX_FLUSHES : Int32 = 4

///|
/// Create a bounded-cache Lazy Hybrid DFA with strict `max_cache_bytes` limit.
pub fn LazyDfa::new(
  nfa : LinearNfa,
  classes : CharClasses,
  max_cache_bytes~ : Int32 = 2097152,
  unanchored~ : Bool = true,
  prune_after_match~ : Bool = true,
  collect_all~ : Bool = false,
) -> LazyDfa {
  let stride = if classes.num_classes < 1 { 1 } else { classes.num_classes }
  let state_bytes = stride * 4 + 64
  let cap = if max_cache_bytes < state_bytes * 4 {
    state_bytes * 4
  } else {
    max_cache_bytes
  }
  let dfa : LazyDfa = {
    nfa,
    classes,
    max_cache_bytes: cap,
    stride,
    state_bytes,
    unanchored,
    prune_after_match,
    collect_all,
    trans: [],
    subsets: [],
    accept: [],
    match_ids: [],
    key_map: Map([]),
    used_bytes: 0,
    flushes: 0,
    start_state: DFA_DEAD,
  }
  dfa.reset_cache()
  dfa
}

///|
fn LazyDfa::reset_cache(self : LazyDfa) -> Unit {
  self.trans = Array::make(self.stride * 2, DFA_DEAD)
  self.subsets = [[], []]
  self.accept = [false, false]
  self.match_ids = [[], []]
  self.key_map = Map([])
  self.used_bytes = self.state_bytes * 2
  let init_seeds = if self.nfa.start >= 0 { [self.nfa.start] } else { [] }
  let (subset, is_acc, mids) = self.epsilon_closure(init_seeds)
  self.start_state = self.intern_state(subset, is_acc, mids)
}

///|
fn LazyDfa::epsilon_closure(
  self : LazyDfa,
  seeds : Array[Int32],
) -> (Array[Int32], Bool, Array[Int32]) {
  let n = self.nfa.states.length()
  let seen = Array::make(n, false)
  let out : Array[Int32] = []
  let mids : Array[Int32] = []
  let mut is_acc = false
  let mut stopped = false
  fn visit(s : Int32) -> Unit {
    if stopped || s < 0 || s >= n || seen[s] {
      return
    }
    seen[s] = true
    match self.nfa.states[s] {
      Split(x~, y~) | LoopSplit(x~, y~) => {
        visit(x)
        visit(y)
      }
      Save(next=nx, ..) | Keep(next=nx) => visit(nx)
      Match(pattern_id~) =>
        if pattern_id >= 0 {
          is_acc = true
          if self.collect_all && !mids.contains(pattern_id) {
            mids.push(pattern_id)
          }
          if self.prune_after_match {
            stopped = true
          }
        }
      _ => out.push(s)
    }
  }
  for s in seeds {
    visit(s)
  }
  (out, is_acc, mids)
}

///|
fn subset_key(
  subset : Array[Int32],
  is_acc : Bool,
  mids : Array[Int32],
) -> String {
  let buf = StringBuilder::StringBuilder()
  if is_acc {
    buf.write_char('1')
    for id in mids {
      buf.write_char(':')
      buf.write_string(id.to_string())
    }
  } else {
    buf.write_char('0')
  }
  for s in subset {
    buf.write_char(',')
    buf.write_string(s.to_string())
  }
  buf.to_string()
}

///|
fn LazyDfa::intern_state(
  self : LazyDfa,
  subset : Array[Int32],
  is_acc : Bool,
  mids : Array[Int32],
) -> Int32 {
  if subset.length() == 0 && !is_acc {
    return DFA_DEAD
  }
  let key = subset_key(subset, is_acc, mids)
  match self.key_map.get(key) {
    Some(id) => return id
    None => ()
  }
  if self.used_bytes + self.state_bytes > self.max_cache_bytes {
    return DFA_UNKNOWN
  }
  let id = self.subsets.length()
  self.subsets.push(subset)
  self.accept.push(is_acc)
  self.match_ids.push(mids)
  for _ in 0..<self.stride {
    self.trans.push(DFA_UNKNOWN)
  }
  self.key_map.set(key, id)
  self.used_bytes = self.used_bytes + self.state_bytes
  id
}

///|
fn LazyDfa::step(self : LazyDfa, state : Int32, cls : Int32) -> Int32 {
  let slot = state * self.stride + cls
  let cached = self.trans[slot]
  if cached != DFA_UNKNOWN {
    return cached
  }
  let rep = self.classes.representatives[cls]
  let seeds : Array[Int32] = []
  for s in self.subsets[state] {
    match self.nfa.states[s] {
      Char(code~, next~) => if rep == code { seeds.push(next) }
      Any(except_newline~, next~) =>
        if !except_newline || rep != '\n'.to_int() {
          seeds.push(next)
        }
      Class(set~, next~) => if set.contains(rep) { seeds.push(next) }
      _ => ()
    }
  }
  if self.unanchored &&
    self.nfa.start >= 0 &&
    !(self.prune_after_match && self.accept[state]) {
    seeds.push(self.nfa.start)
  }
  let (next_sub, is_acc, mids) = self.epsilon_closure(seeds)
  let next_id = self.intern_state(next_sub, is_acc, mids)
  if next_id != DFA_UNKNOWN {
    self.trans[slot] = next_id
    return next_id
  }
  if self.flushes >= DFA_MAX_FLUSHES {
    return DFA_UNKNOWN
  }
  self.flushes = self.flushes + 1
  self.reset_cache()
  self.intern_state(next_sub, is_acc, mids)
}

///|
fn LazyDfa::find_end(
  self : LazyDfa,
  chars : Array[Int32],
  pos : Int32,
  end : Int32,
  prefilter : Prefilter,
) -> (Int32, Bool) {
  let mut state = self.start_state
  let mut best_end : Int32 = -1
  if self.accept[state] {
    best_end = pos
    if self.prune_after_match && self.subsets[state].length() == 0 {
      return (best_end, false)
    }
  }
  let mut sp = pos
  while sp < end {
    if self.unanchored &&
      best_end < 0 &&
      state == self.start_state &&
      prefilter.is_active() {
      match prefilter.find_next(chars, sp, end) {
        None => return (-1, false)
        Some(jump) => sp = jump
      }
    }
    let cls = self.classes.classify(chars[sp])
    let next = self.step(state, cls)
    if next == DFA_UNKNOWN {
      return (-1, true)
    }
    state = next
    sp = sp + 1
    if state == DFA_DEAD {
      break
    }
    if self.accept[state] {
      best_end = sp
      if self.prune_after_match && self.subsets[state].length() == 0 {
        break
      }
    }
  }
  (best_end, false)
}

///|
fn LazyDfa::find_start_rev(
  self : LazyDfa,
  chars : Array[Int32],
  pos : Int32,
  match_end : Int32,
) -> (Int32, Bool) {
  let mut state = self.start_state
  let mut best_start : Int32 = -1
  if self.accept[state] {
    best_start = match_end
  }
  let mut sp = match_end - 1
  while sp >= pos {
    let cls = self.classes.classify(chars[sp])
    let next = self.step(state, cls)
    if next == DFA_UNKNOWN {
      return (-1, true)
    }
    state = next
    if state == DFA_DEAD {
      break
    }
    if self.accept[state] {
      best_start = sp
    }
    sp = sp - 1
  }
  (best_start, false)
}

///|
/// Run two-pass Forward + Reverse Lazy Hybrid DFA search on `chars[pos..end)`.
pub fn dfa_search(
  fwd_nfa : LinearNfa,
  rev_nfa : LinearNfa,
  classes : CharClasses,
  chars : Array[Int32],
  pos : Int32,
  end : Int32,
  anchored_start~ : Bool = false,
  anchored_end~ : Bool = false,
  max_cache_bytes~ : Int32 = 2097152,
  prefilter~ : Prefilter = Prefilter::none(),
) -> DfaOutcome {
  if anchored_end {
    let dfa = LazyDfa::new(
      fwd_nfa,
      classes,
      max_cache_bytes~,
      unanchored=false,
      prune_after_match=false,
    )
    let mut state = dfa.start_state
    for sp = pos; sp < end; sp = sp + 1 {
      state = dfa.step(state, classes.classify(chars[sp]))
      if state == DFA_UNKNOWN {
        return Fallback
      }
      if state == DFA_DEAD {
        return NoMatch
      }
    }
    return if dfa.accept[state] { Hit(start=pos, end~) } else { NoMatch }
  }
  let fwd = LazyDfa::new(
    fwd_nfa,
    classes,
    max_cache_bytes~,
    unanchored=!anchored_start,
    prune_after_match=true,
  )
  let pf = if anchored_start { Prefilter::none() } else { prefilter }
  let (match_end, thrashed) = fwd.find_end(chars, pos, end, pf)
  if thrashed {
    return Fallback
  }
  if match_end < 0 {
    return NoMatch
  }
  if anchored_start {
    return Hit(start=pos, end=match_end)
  }
  let rev = LazyDfa::new(
    rev_nfa,
    classes,
    max_cache_bytes~,
    unanchored=false,
    prune_after_match=false,
  )
  let (match_start, rev_thrashed) = rev.find_start_rev(chars, pos, match_end)
  if rev_thrashed || match_start < 0 {
    return Fallback
  }
  Hit(start=match_start, end=match_end)
}
