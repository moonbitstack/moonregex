// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Matcher::exec_backref(
  self : Matcher,
  saves : Array[Int32],
  sp : Int32,
  slot : Int32,
  icase : Bool,
  fullcase : Bool,
) -> Int32? {
  let s = saves[2 * slot]
  let e = saves[2 * slot + 1]
  if s < 0 {
    return None
  }
  if fullcase {
    return self.match_fold(self.fold_slice(s, e), sp)
  }
  let n = e - s
  let here = if sp + n > self.len { self.len - sp } else { n }
  for i = 0; i < here; i = i + 1 {
    let a = self.chars[sp + i]
    let b = self.chars[s + i]
    if a != b && !(icase && same_case(a, b)) {
      return None
    }
  }
  if sp + n > self.len {
    if !self.partial {
      return None
    }
    self.past_end[0] = self.past_end[0] + 1
  }
  Some(sp + here)
}

///|
fn Matcher::exec_lookbehind(
  self : Matcher,
  id : Int32,
  positive : Bool,
  sp : Int32,
  saves : Array[Int32],
  hist : Array[(Int32, Int32, Int32)],
  fz : Array[FuzzyOutcome?],
) -> (Array[Int32], Array[(Int32, Int32, Int32)])? raise @parse.Refused {
  let sub = self.program.extra.get(id).unwrap()
  let mut found = false
  let mut found_saves = saves
  let mut found_hist = hist
  let outer_len = self.len
  let outer_partial = self.partial
  self.len = sp
  self.partial = false
  for j = 0; j <= sp; j = j + 1 {
    match self.run(sub, 0, j, clone_saves(saves), hist.copy(), fz) {
      Matched(end=esp, saves=ns, history=nh) =>
        if esp == sp {
          found = true
          found_saves = ns
          found_hist = nh
          break
        }
      _ => ()
    }
  }
  self.len = outer_len
  self.partial = outer_partial
  if found == positive {
    Some((found_saves, found_hist))
  } else {
    None
  }
}

///|
fn Matcher::exec_star(
  self : Matcher,
  code : Array[Inst],
  pc : Int32,
  body_id : Int32,
  greedy : Bool,
  sp : Int32,
  saves : Array[Int32],
  hist : Array[(Int32, Int32, Int32)],
  fz : Array[FuzzyOutcome?],
) -> Flow raise @parse.Refused {
  let sub = self.program.extra.get(body_id).unwrap()
  if greedy {
    let turns : Array[(Int32, Array[Int32], Array[(Int32, Int32, Int32)])] = []
    let mut cur_sp = sp
    let mut cur_saves = saves
    let mut cur_hist = hist
    while true {
      match
        self.run(sub, 0, cur_sp, clone_saves(cur_saves), cur_hist.copy(), fz) {
        Matched(end=esp, saves=ns, history=nh) => {
          let progressed = esp > cur_sp
          let stop_saves = if !progressed { ns } else { cur_saves }
          let stop_hist = if !progressed { nh } else { cur_hist }
          turns.push((cur_sp, stop_saves, stop_hist))
          if !progressed {
            break
          }
          cur_sp = esp
          cur_saves = ns
          cur_hist = nh
        }
        Failed | ThenFailed => {
          turns.push((cur_sp, cur_saves, cur_hist))
          break
        }
        other => return other
      }
    }
    let mut i = turns.length() - 1
    while i >= 0 {
      let (csp, csaves, chist) = turns[i]
      match self.run(code, pc + 1, csp, clone_saves(csaves), chist.copy(), fz) {
        Failed => ()
        other => return other
      }
      i = i - 1
    }
    Failed
  } else {
    let mut cur_sp = sp
    let mut cur_saves = saves
    let mut cur_hist = hist
    while true {
      let (progressed, esp, ns, nh) = match
        self.run(sub, 0, cur_sp, clone_saves(cur_saves), cur_hist.copy(), fz) {
        Matched(end=e, saves=s, history=h) => (e > cur_sp, e, s, h)
        Failed | ThenFailed => (false, cur_sp, cur_saves, cur_hist)
        other => return other
      }
      let stop_saves = if !progressed { ns } else { cur_saves }
      let stop_hist = if !progressed { nh } else { cur_hist }
      match
        self.run(
          code,
          pc + 1,
          cur_sp,
          clone_saves(stop_saves),
          stop_hist.copy(),
          fz,
        ) {
        Failed => ()
        other => return other
      }
      if !progressed {
        return Failed
      }
      cur_sp = esp
      cur_saves = ns
      cur_hist = nh
    } nobreak {
      Failed
    }
  }
}

///|
fn find_mark(marks : Array[(String, Int32)], name : String?) -> Int32? {
  let mut i = marks.length() - 1
  while i >= 0 {
    let (mn, pos) = marks[i]
    match name {
      None => return Some(pos)
      Some(n) => if mn == n { return Some(pos) }
    }
    i = i - 1
  }
  None
}
