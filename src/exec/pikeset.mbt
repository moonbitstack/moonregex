// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Single-pass multi-pattern PikeVM collecting every matching `pattern_id`
/// in `nfa` over `chars[0..len)`.
pub fn pike_set_matches(
  nfa : LinearNfa,
  chars : Array[Int32],
  early_exit~ : Bool = false,
  anchored_start~ : Bool = false,
  anchored_end~ : Bool = false,
) -> Array[Bool] {
  let matched = Array::make(nfa.pattern_count, false)
  let num_states = nfa.states.length()
  if num_states == 0 || nfa.pattern_count == 0 {
    return matched
  }
  let len = chars.length()
  let visited = Array::make(num_states, 0)
  let mut gen = 0
  let mut cur : Array[Int32] = []
  let mut next : Array[Int32] = []
  let scratch : Array[Int32] = []
  let future : Map[Int32, Array[Int32]] = Map([])
  let mut graphemes : Array[Bool]? = None
  fn expand(state : Int32, sp : Int32, out : Array[Int32]) -> Unit {
    if visited[state] == gen {
      return
    }
    visited[state] = gen
    match nfa.states[state] {
      Split(x~, y~) | LoopSplit(x~, y~) => {
        expand(x, sp, out)
        expand(y, sp, out)
      }
      Save(next=nx, ..) | Keep(next=nx) => expand(nx, sp, out)
      Anchor(kind~, next=nx) =>
        if eval_anchor(chars, len, 0, kind, sp) {
          expand(nx, sp, out)
        }
      StringClass(set~, next=nx) => {
        out.push(state)
        if set.contains("") {
          expand(nx, sp, out)
        }
      }
      _ => out.push(state)
    }
  }
  for sp = 0; sp <= len; sp = sp + 1 {
    gen = gen + 1
    let active : Array[Int32] = []
    for s in cur {
      expand(s, sp, active)
    }
    match future.get(sp) {
      Some(arr) => {
        for s in arr {
          expand(s, sp, active)
        }
        future.remove(sp)
      }
      None => ()
    }
    if !anchored_start || sp == 0 {
      expand(nfa.start, sp, active)
    }
    next = []
    for s in active {
      match nfa.states[s] {
        Match(pattern_id~) =>
          if !anchored_end || sp == len {
            matched[pattern_id] = true
            if early_exit {
              return matched
            }
          }
        Char(code~, next=nx) =>
          if sp < len && chars[sp] == code {
            next.push(nx)
          }
        Any(except_newline~, next=nx) =>
          if sp < len && (!except_newline || chars[sp] != '\n'.to_int()) {
            next.push(nx)
          }
        Class(set~, next=nx) =>
          if sp < len && set.contains(chars[sp]) {
            next.push(nx)
          }
        Fold(codes~, next=nx) => {
          let mut at = sp
          let mut i = 0
          let mut ok = true
          while i < codes.length() {
            if at >= len {
              ok = false
              break
            }
            scratch.clear()
            @prop.fold_into(chars[at], scratch)
            if i + scratch.length() > codes.length() {
              ok = false
              break
            }
            for j, c in scratch {
              if codes[i + j] != c {
                ok = false
                break
              }
            }
            if !ok {
              break
            }
            i += scratch.length()
            at += 1
          }
          if ok {
            if at == sp + 1 {
              next.push(nx)
            } else if at > sp + 1 {
              push_future_id(future, at, nx)
            }
          }
        }
        StringClass(set~, next=nx) =>
          for target in set.match_ends(chars, sp, len) {
            if target == sp + 1 {
              next.push(nx)
            } else if target > sp + 1 {
              push_future_id(future, target, nx)
            }
          }
        Grapheme(next=nx) =>
          if sp < len {
            let bounds = match graphemes {
              Some(b) => b
              None => {
                let b = @segment.grapheme_boundaries(chars)
                graphemes = Some(b)
                b
              }
            }
            let mut target = sp + 1
            while target < len && !bounds[target - 1] {
              target = target + 1
            }
            if target == sp + 1 {
              next.push(nx)
            } else {
              push_future_id(future, target, nx)
            }
          }
        _ => ()
      }
    }
    cur = next
  }
  matched
}

///|
fn push_future_id(
  future : Map[Int32, Array[Int32]],
  target : Int32,
  st : Int32,
) -> Unit {
  match future.get(target) {
    Some(a) => a.push(st)
    None => future.set(target, [st])
  }
}
