// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn clone_saves(a : Array[Int32]) -> Array[Int32] {
  let r = Array::make(a.length(), 0)
  for i in 0..<a.length() {
    r[i] = a[i]
  }
  r
}

///|
fn same_case(a : Int32, b : Int32) -> Bool {
  @prop.fold(a.unsafe_to_char()) == @prop.fold(b.unsafe_to_char())
}

///|
fn Matcher::fold_slice(
  self : Matcher,
  from : Int32,
  to : Int32,
) -> Array[Int32] {
  let out : Array[Int32] = []
  for i = from; i < to; i = i + 1 {
    @prop.fold_into(self.chars[i], out)
  }
  out
}

///|
fn Matcher::match_fold(
  self : Matcher,
  target : Array[Int32],
  sp : Int32,
) -> Int32? {
  let n = target.length()
  let mut at = sp
  let mut i = 0
  while i < n {
    if at >= self.len {
      if self.partial {
        self.past_end[0] = self.past_end[0] + 1
        return Some(at)
      }
      return None
    }
    self.scratch.clear()
    @prop.fold_into(self.chars[at], self.scratch)
    if i + self.scratch.length() > n {
      return None
    }
    for j, c in self.scratch {
      if target[i + j] != c {
        return None
      }
    }
    i += self.scratch.length()
    at += 1
  }
  Some(at)
}

///|
fn Matcher::reads_past_end(self : Matcher, sp : Int32) -> Bool {
  if self.partial && sp >= self.len {
    self.past_end[0] = self.past_end[0] + 1
    true
  } else {
    false
  }
}

///|
fn Matcher::bt_grapheme_end(self : Matcher, sp : Int32) -> Int32 {
  let bounds = match self.graphemes {
    Some(b) => b
    None => {
      let b = @segment.grapheme_boundaries(self.chars)
      self.graphemes = Some(b)
      b
    }
  }
  let mut end = sp + 1
  while end < self.len && !bounds[end - 1] {
    end = end + 1
  }
  end
}

///|
fn truncate_marks(a : Array[(String, Int32)], n : Int32) -> Unit {
  while a.length() > n {
    ignore(a.pop())
  }
}

///|
fn truncate_hist(a : Array[(Int32, Int32, Int32)], n : Int32) -> Unit {
  while a.length() > n {
    ignore(a.pop())
  }
}

///|
fn push_end_choices(
  stack : Array[ChoiceFrame],
  next_pc : Int32,
  ends : Array[Int32],
  saves : Array[Int32],
  hist_len : Int32,
  marks_len : Int32,
  fz_saved : FuzzyOutcome?,
  past_end_saved : Int32,
) -> Unit {
  let mut k = ends.length() - 1
  while k >= 1 {
    stack.push({
      pc: next_pc,
      sp: ends[k],
      saves: clone_saves(saves),
      hist_len,
      marks_len,
      fz_saved,
      past_end_saved,
      is_alt: false,
    })
    k = k - 1
  }
}

///|
fn push_fuzzy_choices(
  stack : Array[ChoiceFrame],
  next_pc : Int32,
  cands : Array[FuzzyOutcome],
  saves : Array[Int32],
  hist_len : Int32,
  marks_len : Int32,
  past_end_saved : Int32,
) -> Unit {
  let mut k = cands.length() - 1
  while k >= 1 {
    stack.push({
      pc: next_pc,
      sp: cands[k].end,
      saves: clone_saves(saves),
      hist_len,
      marks_len,
      fz_saved: Some(cands[k]),
      past_end_saved,
      is_alt: false,
    })
    k = k - 1
  }
}

///|
fn Matcher::exec_ext(
  self : Matcher,
  inst : Inst,
  pc : Int32,
  sp : Int32,
  saves : Array[Int32],
  hist : Array[(Int32, Int32, Int32)],
  fz : Array[FuzzyOutcome?],
  stack : Array[ChoiceFrame],
  program : Program,
) -> Flow raise @parse.Refused {
  match inst {
    Atomic(id~) =>
      self.run(
        program.extra.get(id).unwrap(),
        0,
        sp,
        clone_saves(saves),
        hist.copy(),
        fz,
      )
    Lookahead(id~, positive~) => {
      let sub = program.extra.get(id).unwrap()
      match self.run(sub, 0, sp, clone_saves(saves), hist.copy(), fz) {
        Matched(saves=ns, history=nh, ..) =>
          if positive {
            Matched(end=sp, saves=ns, history=nh)
          } else {
            Failed
          }
        Failed | ThenFailed =>
          if !positive {
            Matched(end=sp, saves~, history=hist)
          } else {
            Failed
          }
        other => other
      }
    }
    Lookbehind(id~, positive~) =>
      match self.exec_lookbehind(id, positive, sp, saves, hist, fz) {
        Some((ns, nh)) => Matched(end=sp, saves=ns, history=nh)
        None => Failed
      }
    CondGroup(slot~, yes_id~, no_id~) => {
      let bid = if saves[2 * slot] >= 0 { yes_id } else { no_id }
      self.run(
        program.extra.get(bid).unwrap(),
        0,
        sp,
        clone_saves(saves),
        hist.copy(),
        fz,
      )
    }
    CondLook(id~, yes_id~, no_id~) => {
      let cond_ok = match
        self.run(
          program.extra.get(id).unwrap(),
          0,
          sp,
          clone_saves(saves),
          hist.copy(),
          fz,
        ) {
        Matched(..) => true
        _ => false
      }
      let bid = if cond_ok { yes_id } else { no_id }
      self.run(
        program.extra.get(bid).unwrap(),
        0,
        sp,
        clone_saves(saves),
        hist.copy(),
        fz,
      )
    }
    CondRecurse(cond~, yes_id~, no_id~) => {
      let inside = match cond {
        AnyRecursion => self.recurse.length() > 0
        GroupRecursion(slot~) => self.recurse.contains(slot)
        NamedRecursion(name~) =>
          match program.groupindex.get(name) {
            None => false
            Some(slots) => self.recurse.contains(slots[0])
          }
      }
      let bid = if inside { yes_id } else { no_id }
      self.run(
        program.extra.get(bid).unwrap(),
        0,
        sp,
        clone_saves(saves),
        hist.copy(),
        fz,
      )
    }
    RecurseGroup(slot~) => {
      if self.recurse.length() >= self.recurse_limit[0] {
        return Failed
      }
      let sub = match program.group_codes.get(slot) {
        Some(s) => s
        None => [Match]
      }
      self.recurse.push(slot)
      let outer_s = saves[2 * slot]
      let outer_e = saves[2 * slot + 1]
      let res = self.run(sub, 0, sp, clone_saves(saves), hist.copy(), fz)
      ignore(self.recurse.pop())
      match res {
        Matched(end=esp, saves=ns, history=nh) => {
          ns[2 * slot] = outer_s
          ns[2 * slot + 1] = outer_e
          Matched(end=esp, saves=ns, history=nh)
        }
        other => other
      }
    }
    RecurseWhole => {
      if self.recurse.length() >= self.recurse_limit[0] {
        return Failed
      }
      self.recurse.push(-1)
      let res = self.run(
        program.code,
        0,
        sp,
        clone_saves(saves),
        hist.copy(),
        fz,
      )
      ignore(self.recurse.pop())
      res
    }
    FuzzyLit(target~, ins~, del~, sub~, err~, w_ins~, w_del~, w_sub~, max_cost~) => {
      let cands = fuzzy_lit_candidates(
        self.chars,
        sp,
        self.len,
        target,
        ins,
        del,
        sub,
        err,
        w_ins,
        w_del,
        w_sub,
        max_cost,
      )
      if cands.length() == 0 {
        Failed
      } else {
        push_fuzzy_choices(
          stack,
          pc + 1,
          cands,
          saves,
          hist.length(),
          self.marks.length(),
          self.past_end[0],
        )
        fz[0] = Some(cands[0])
        Matched(end=cands[0].end, saves~, history=hist)
      }
    }
    FuzzySub(nfa_id~, ins~, del~, sub~, err~, w_ins~, w_del~, w_sub~, max_cost~) => {
      let nfa = program.fuzzy_nfas.get(nfa_id).unwrap()
      let cands = fuzzy_subexpr_candidates(
        nfa,
        self.chars,
        sp,
        self.len,
        ins,
        del,
        sub,
        err,
        w_ins,
        w_del,
        w_sub,
        max_cost,
      )
      if cands.length() == 0 {
        Failed
      } else {
        push_fuzzy_choices(
          stack,
          pc + 1,
          cands,
          saves,
          hist.length(),
          self.marks.length(),
          self.past_end[0],
        )
        fz[0] = Some(cands[0])
        Matched(end=cands[0].end, saves~, history=hist)
      }
    }
    _ => Failed
  }
}
