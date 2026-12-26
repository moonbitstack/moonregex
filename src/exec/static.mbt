// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Exported static DFA transition table for compile-time `#regex.compile`
/// `.g.mbt` code generation.
pub struct StaticDfa {
  ascii_class : Array[Int32]
  non_ascii_class : Int32
  num_classes : Int32
  num_states : Int32
  start_state : Int32
  trans : Array[Int32]
  accept : Array[Bool]
}

///|
/// Eagerly materialize a compact static DFA table for `#regex.compile` codegen
/// when the pattern is anchor-free, ASCII-classifiable, and fits within
/// `max_states`.
pub fn export_static_dfa(
  nfa : LinearNfa,
  max_states~ : Int32 = 128,
) -> StaticDfa? {
  for st in nfa.states {
    match st {
      Anchor(_) | Fold(_) | StringClass(_) | Grapheme(_) | Keep(_) =>
        return None
      _ => ()
    }
  }
  let classes = build_char_classes(nfa)
  if classes.num_classes > 64 {
    return None
  }
  for b in classes.boundaries {
    if b > 128 {
      return None
    }
  }
  let dfa = LazyDfa::new(
    nfa,
    classes,
    max_cache_bytes=(max_states + 4) * (classes.num_classes * 4 + 64),
    unanchored=true,
    prune_after_match=false,
  )
  let queue : Array[Int32] = [dfa.start_state]
  let mut head = 0
  while head < queue.length() {
    let st = queue[head]
    head = head + 1
    if dfa.subsets.length() > max_states {
      return None
    }
    for cls in 0..<classes.num_classes {
      let before_n = dfa.subsets.length()
      let next = dfa.step(st, cls)
      if next == DFA_UNKNOWN || dfa.flushes > 0 {
        return None
      }
      if next >= before_n {
        queue.push(next)
      }
    }
  }
  Some({
    ascii_class: classes.ascii,
    non_ascii_class: classes.classify(128),
    num_classes: classes.num_classes,
    num_states: dfa.subsets.length(),
    start_state: dfa.start_state,
    trans: dfa.trans,
    accept: dfa.accept,
  })
}

///|
/// Single-pass multi-pattern Lazy DFA scan for `RegexSet`.
pub fn dfa_set_matches(
  nfa : LinearNfa,
  classes : CharClasses,
  chars : Array[Int32],
  max_cache_bytes~ : Int32 = 2097152,
  early_exit~ : Bool = false,
  anchored_start~ : Bool = false,
  anchored_end~ : Bool = false,
) -> Array[Bool]? {
  let matched = Array::make(nfa.pattern_count, false)
  let dfa = LazyDfa::new(
    nfa,
    classes,
    max_cache_bytes~,
    unanchored=!anchored_start,
    prune_after_match=false,
    collect_all=true,
  )
  let mut state = dfa.start_state
  let len = chars.length()
  if !anchored_end || len == 0 {
    for id in dfa.match_ids[state] {
      matched[id] = true
      if early_exit {
        return Some(matched)
      }
    }
  }
  for sp = 0; sp < len; sp = sp + 1 {
    state = dfa.step(state, classes.classify(chars[sp]))
    if state == DFA_UNKNOWN {
      return None
    }
    if state == DFA_DEAD {
      break
    }
    if !anchored_end || sp + 1 == len {
      for id in dfa.match_ids[state] {
        matched[id] = true
        if early_exit {
          return Some(matched)
        }
      }
    }
  }
  Some(matched)
}
