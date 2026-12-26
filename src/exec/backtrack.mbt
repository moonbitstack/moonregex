// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Explicit control-flow outcome for the backtracking VM — replaces the old
/// anti-pattern of abusing public `Refused` exceptions for PCRE verbs.
priv enum Flow {
  Matched(
    end~ : Int32,
    saves~ : Array[Int32],
    history~ : Array[(Int32, Int32, Int32)],
  )
  Failed
  Accepted(start~ : Int32, end~ : Int32)
  Committed
  Pruned
  Skipped(target~ : Int32)
  ThenFailed
}

///|
/// Explicit heap-allocated choice frame for non-recursive backtracking.
priv struct ChoiceFrame {
  pc : Int32
  sp : Int32
  saves : Array[Int32]
  hist_len : Int32
  marks_len : Int32
  fz_saved : FuzzyOutcome?
  past_end_saved : Int32
  is_alt : Bool
}

///|
priv struct Matcher {
  program : Program
  chars : Array[Int32]
  mut len : Int32
  pos : Int32
  limit : Array[Int32]
  recurse_limit : Array[Int32]
  steps : Array[Int32]
  recurse : Array[Int32]
  marks : Array[(String, Int32)]
  mut attempt : Int32
  mut must_advance : Bool
  require_end : Bool
  mut graphemes : Array[Bool]?
  mut partial : Bool
  past_end : Array[Int32]
  scratch : Array[Int32]
  call_depth : Array[Int32]
}

///|
fn Matcher::run(
  self : Matcher,
  code : Array[Inst],
  entry : Int32,
  sp0 : Int32,
  saves0 : Array[Int32],
  hist0 : Array[(Int32, Int32, Int32)],
  fz : Array[FuzzyOutcome?],
) -> Flow raise @parse.Refused {
  let max_depth = 512
  if self.call_depth[0] >= max_depth {
    raise @parse.Exceeded(limit=max_depth, got=self.call_depth[0] + 1)
  }
  self.call_depth[0] = self.call_depth[0] + 1
  defer {
    self.call_depth[0] = self.call_depth[0] - 1
  }
  self.run_stack(code, entry, sp0, saves0, hist0, fz)
}

///|
/// Explicit choice-stack VM loop executing `code` with bounded step budget and
/// zero exception-based control flow.
fn Matcher::run_stack(
  self : Matcher,
  code : Array[Inst],
  entry : Int32,
  sp0 : Int32,
  saves0 : Array[Int32],
  hist0 : Array[(Int32, Int32, Int32)],
  fz : Array[FuzzyOutcome?],
) -> Flow raise @parse.Refused {
  let stack : Array[ChoiceFrame] = []
  let mut saves = saves0
  let mut hist = hist0
  let mut sp = sp0
  let mut pc = entry
  let program = self.program
  fn backtrack(flow : Flow) -> Bool {
    match flow {
      Failed =>
        match stack.pop() {
          None => false
          Some(f) => {
            pc = f.pc
            sp = f.sp
            saves = f.saves
            truncate_hist(hist, f.hist_len)
            truncate_marks(self.marks, f.marks_len)
            fz[0] = f.fz_saved
            self.past_end[0] = f.past_end_saved
            true
          }
        }
      ThenFailed => {
        while stack.length() > 0 {
          let f = stack.pop().unwrap()
          if f.is_alt {
            pc = f.pc
            sp = f.sp
            saves = f.saves
            truncate_hist(hist, f.hist_len)
            truncate_marks(self.marks, f.marks_len)
            fz[0] = f.fz_saved
            self.past_end[0] = f.past_end_saved
            return true
          }
        }
        false
      }
      _ => false
    }
  }
  while true {
    self.steps[0] = self.steps[0] + 1
    if self.steps[0] > self.limit[0] {
      raise @parse.Exceeded(limit=self.limit[0], got=self.steps[0])
    }
    if pc < 0 {
      if !backtrack(Failed) {
        return Failed
      }
      continue
    }
    if pc >= code.length() {
      return Matched(end=sp, saves~, history=hist)
    }
    match code[pc] {
      Char(code=c) =>
        if sp < self.len && self.chars[sp] == c {
          sp = sp + 1
          pc = pc + 1
        } else if self.reads_past_end(sp) {
          pc = pc + 1
        } else if !backtrack(Failed) {
          return Failed
        }
      Fold(codes~) =>
        match self.match_fold(codes, sp) {
          Some(next) => {
            sp = next
            pc = pc + 1
          }
          None => if !backtrack(Failed) { return Failed }
        }
      Any(except_newline~) =>
        if sp < self.len && (!except_newline || self.chars[sp] != '\n'.to_int()) {
          sp = sp + 1
          pc = pc + 1
        } else if self.reads_past_end(sp) {
          pc = pc + 1
        } else if !backtrack(Failed) {
          return Failed
        }
      Class(set~) =>
        if sp < self.len && set.contains(self.chars[sp]) {
          sp = sp + 1
          pc = pc + 1
        } else if self.reads_past_end(sp) {
          pc = pc + 1
        } else if !backtrack(Failed) {
          return Failed
        }
      StringClass(set~) => {
        let ends = set.match_ends(self.chars, sp, self.len)
        if ends.length() == 0 {
          if self.reads_past_end(sp) {
            pc = pc + 1
          } else if !backtrack(Failed) {
            return Failed
          }
        } else {
          push_end_choices(
            stack,
            pc + 1,
            ends,
            saves,
            hist.length(),
            self.marks.length(),
            fz[0],
            self.past_end[0],
          )
          sp = ends[0]
          pc = pc + 1
        }
      }
      Anchor(kind~) =>
        if eval_anchor(self.chars, self.len, self.pos, kind, sp) {
          pc = pc + 1
        } else if !backtrack(Failed) {
          return Failed
        }
      Split(x~, y~) => {
        stack.push({
          pc: y,
          sp,
          saves: clone_saves(saves),
          hist_len: hist.length(),
          marks_len: self.marks.length(),
          fz_saved: fz[0],
          past_end_saved: self.past_end[0],
          is_alt: true,
        })
        pc = x
      }
      SplitLazy(x~, y~) => {
        stack.push({
          pc: x,
          sp,
          saves: clone_saves(saves),
          hist_len: hist.length(),
          marks_len: self.marks.length(),
          fz_saved: fz[0],
          past_end_saved: self.past_end[0],
          is_alt: false,
        })
        pc = y
      }
      Jmp(x~) =>
        if x < pc && self.partial && sp >= self.len {
          pc = pc + 1
        } else {
          pc = x
        }
      Save(slot~) => {
        saves[slot] = sp
        if slot >= 2 && slot % 2 == 1 {
          let g = slot / 2
          let s = saves[2 * g]
          if s >= 0 {
            hist.push((g, s, sp))
          }
        }
        pc = pc + 1
      }
      Match =>
        if self.call_depth[0] == 1 &&
          (
            (self.must_advance && sp == self.attempt) ||
            (self.require_end && sp != self.len)
          ) {
          if !backtrack(Failed) {
            return Failed
          }
        } else {
          return Matched(end=sp, saves~, history=hist)
        }
      Backref(slot~, icase~, fullcase~) =>
        match self.exec_backref(saves, sp, slot, icase, fullcase) {
          Some(next) => {
            sp = next
            pc = pc + 1
          }
          None => if !backtrack(Failed) { return Failed }
        }
      Keep => {
        saves[0] = sp
        pc = pc + 1
      }
      Grapheme =>
        if sp < self.len {
          sp = self.bt_grapheme_end(sp)
          pc = pc + 1
        } else if self.reads_past_end(sp) {
          pc = pc + 1
        } else if !backtrack(Failed) {
          return Failed
        }
      Star(body_id~, greedy~) => {
        let flow = self.exec_star(
          code, pc, body_id, greedy, sp, saves, hist, fz,
        )
        match flow {
          Matched(..) | Accepted(..) | Committed | Pruned | Skipped(..) =>
            return flow
          Failed => if !backtrack(Failed) { return Failed }
          ThenFailed => if !backtrack(ThenFailed) { return ThenFailed }
        }
      }
      Accept => return Accepted(start=saves[0], end=sp)
      Fail => if !backtrack(Failed) { return Failed }
      Commit => return Committed
      Fence | Version => pc = pc + 1
      Prune => return Pruned
      Then => if !backtrack(ThenFailed) { return ThenFailed }
      Skip(name~) => {
        let target = find_mark(self.marks, name).unwrap_or(self.pos)
        return Skipped(target~)
      }
      Mark(name~) => {
        self.marks.push((name, sp))
        pc = pc + 1
      }
      Limit(kind~, n~) => {
        match kind {
          Match => self.limit[0] = n
          Recursion => self.recurse_limit[0] = n
        }
        pc = pc + 1
      }
      other =>
        match self.exec_ext(other, pc, sp, saves, hist, fz, stack, program) {
          Matched(end=esp, saves=ns, history=nh) => {
            sp = esp
            saves = ns
            hist = nh
            pc = pc + 1
          }
          Failed => if !backtrack(Failed) { return Failed }
          ThenFailed => if !backtrack(ThenFailed) { return ThenFailed }
          flow => return flow
        }
    }
  } nobreak {
    Failed
  }
}
