// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// One active thread in the $O(n \cdot m)$ Tagged PikeVM.
priv struct PikeThread {
  state : Int32
  slots : Array[Int32]
  history : Array[(Int32, Int32, Int32)]
  rem : Int32
}

///|
priv struct PikeState {
  nfa : LinearNfa
  chars : Array[Int32]
  len : Int32
  search_pos : Int32
  mut graphemes : Array[Bool]?
  scratch : Array[Int32]
  visited : Array[Int32]
  loop_seen : Array[Int32]
  mut sp_gen : Int32
  mut gen : Int32
}

///|
fn PikeState::add_thread(
  self : PikeState,
  list : Array[PikeThread],
  state : Int32,
  sp : Int32,
  slots : Array[Int32],
  history : Array[(Int32, Int32, Int32)],
) -> Unit {
  if self.visited[state] == self.gen {
    return
  }
  match self.nfa.states[state] {
    Split(x~, y~) => {
      self.visited[state] = self.gen
      self.add_thread(list, x, sp, slots, history)
      self.add_thread(list, y, sp, slots, history)
    }
    LoopSplit(x~, y~) => {
      if self.loop_seen[state] == self.sp_gen {
        self.add_thread(list, y, sp, slots, history)
        return
      }
      self.loop_seen[state] = self.sp_gen
      self.gen = self.gen + 1
      self.add_thread(list, x, sp, slots, history)
      self.add_thread(list, y, sp, slots, history)
    }
    Save(slot~, next~) => {
      let ns = slots.copy()
      ns[slot] = sp
      let nh = if slot >= 2 && slot % 2 == 1 {
        let grp = slot / 2
        let s = ns[2 * grp]
        if s >= 0 {
          let h = history.copy()
          h.push((grp, s, sp))
          h
        } else {
          history
        }
      } else {
        history
      }
      self.add_thread(list, next, sp, ns, nh)
    }
    Keep(next~) => {
      let ns = slots.copy()
      ns[0] = sp
      self.add_thread(list, next, sp, ns, history)
    }
    Anchor(kind~, next~) =>
      if eval_anchor(self.chars, self.len, self.search_pos, kind, sp) {
        self.add_thread(list, next, sp, slots, history)
      }
    StringClass(set~, next~) => {
      self.visited[state] = self.gen
      list.push({ state, slots, history, rem: 0, })
      if set.contains("") {
        self.add_thread(list, next, sp, slots, history)
      }
    }
    _ => {
      self.visited[state] = self.gen
      list.push({ state, slots, history, rem: 0, })
    }
  }
}

///|
fn eval_anchor(
  chars : Array[Int32],
  len : Int32,
  search_pos : Int32,
  kind : AnchorKind,
  sp : Int32,
) -> Bool {
  match kind {
    TextStart => sp == 0
    TextEnd => sp == len
    LineStart => sp == 0 || chars[sp - 1] == '\n'.to_int()
    LineEnd => sp == len || chars[sp] == '\n'.to_int()
    SoftEnd =>
      sp == len || (sp < len && chars[sp] == '\n'.to_int() && sp + 1 == len)
    WordBoundary(negate~, ascii~) =>
      is_word_boundary_at(chars, len, sp, ascii) != negate
    WordStart =>
      is_word_boundary_at(chars, len, sp, false) &&
      sp < len &&
      is_word_cp(chars[sp], false)
    WordEnd =>
      is_word_boundary_at(chars, len, sp, false) &&
      sp > 0 &&
      is_word_cp(chars[sp - 1], false)
    SearchStart => sp == search_pos
  }
}

///|
fn is_word_cp(code : Int32, ascii : Bool) -> Bool {
  if ascii {
    (code >= 'a'.to_int() && code <= 'z'.to_int()) ||
    (code >= 'A'.to_int() && code <= 'Z'.to_int()) ||
    (code >= '0'.to_int() && code <= '9'.to_int()) ||
    code == '_'.to_int()
  } else {
    @prop.word().contains(code)
  }
}

///|
fn is_word_boundary_at(
  chars : Array[Int32],
  len : Int32,
  sp : Int32,
  ascii : Bool,
) -> Bool {
  let before = if sp > 0 { is_word_cp(chars[sp - 1], ascii) } else { false }
  let at = if sp < len { is_word_cp(chars[sp], ascii) } else { false }
  before != at
}

///|
fn PikeState::match_fold_at(
  self : PikeState,
  target : Array[Int32],
  sp : Int32,
) -> Int32? {
  let n = target.length()
  let mut at = sp
  let mut i = 0
  while i < n {
    if at >= self.len {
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
fn PikeState::grapheme_end(self : PikeState, sp : Int32) -> Int32 {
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
/// Execute the strict $O(n \cdot m)$ Tagged PikeVM over `chars[pos..end)`.
pub fn pike_run(
  nfa : LinearNfa,
  chars : Array[Int32],
  pos : Int32,
  end : Int32,
  anchored_start~ : Bool = false,
  anchored_end~ : Bool = false,
  must_advance~ : Bool = false,
  posix~ : Bool = false,
  prefilter~ : Prefilter = Prefilter::none(),
) -> MatchResult? {
  let num_states = nfa.states.length()
  if num_states == 0 {
    return None
  }
  let nslots = 2 * (nfa.ngroups + 1)
  let st : PikeState = {
    nfa,
    chars,
    len: end,
    search_pos: pos,
    graphemes: None,
    scratch: [],
    visited: Array::make(num_states, 0),
    loop_seen: Array::make(num_states, 0),
    sp_gen: 0,
    gen: 0,
  }
  let mut cur : Array[PikeThread] = []
  let mut next : Array[PikeThread] = []
  let mut best : (Int32, Array[Int32], Array[(Int32, Int32, Int32)])? = None
  let mut sp = pos
  while sp <= end {
    if !anchored_start &&
      best is None &&
      cur.length() == 0 &&
      prefilter.is_active() {
      match prefilter.find_next(chars, sp, end) {
        None => break
        Some(jump) => sp = jump
      }
    }
    st.sp_gen = st.sp_gen + 1
    st.gen = st.gen + 1
    let expanded : Array[PikeThread] = []
    for t in cur {
      if t.rem > 0 {
        expanded.push(t)
      } else {
        st.add_thread(expanded, t.state, sp, t.slots, t.history)
      }
    }
    let allow_start = if anchored_start { sp == pos } else { best is None }
    if allow_start {
      let init_slots = Array::make(nslots, -1)
      if !nfa.has_captures {
        init_slots[0] = sp
      }
      st.add_thread(expanded, nfa.start, sp, init_slots, [])
    }
    next = []
    for t in expanded {
      if t.rem > 0 {
        next.push({
          state: t.state,
          slots: t.slots,
          history: t.history,
          rem: t.rem - 1,
        })
        continue
      }
      match nfa.states[t.state] {
        Match(_) => {
          let ok_end = !anchored_end || sp == end
          let ok_adv = !must_advance || sp > t.slots[0]
          if ok_end && ok_adv {
            let mslots = if nfa.has_captures {
              t.slots
            } else {
              let s = t.slots.copy()
              s[1] = sp
              s
            }
            if !posix {
              best = Some((sp, mslots, t.history))
              break
            } else {
              match best {
                None => best = Some((sp, mslots, t.history))
                Some((pe, ps, _)) =>
                  if mslots[0] < ps[0] || (mslots[0] == ps[0] && sp > pe) {
                    best = Some((sp, mslots, t.history))
                  }
              }
            }
          }
        }
        Char(code~, next=nx) =>
          if sp < end && chars[sp] == code {
            next.push({ state: nx, slots: t.slots, history: t.history, rem: 0, })
          }
        Any(except_newline~, next=nx) =>
          if sp < end && (!except_newline || chars[sp] != '\n'.to_int()) {
            next.push({ state: nx, slots: t.slots, history: t.history, rem: 0, })
          }
        Class(set~, next=nx) =>
          if sp < end && set.contains(chars[sp]) {
            next.push({ state: nx, slots: t.slots, history: t.history, rem: 0, })
          }
        Fold(codes~, next=nx) =>
          match st.match_fold_at(codes, sp) {
            Some(target) =>
              if target > sp {
                next.push({
                  state: nx,
                  slots: t.slots,
                  history: t.history,
                  rem: target - sp - 1,
                })
              }
            None => ()
          }
        StringClass(set~, next=nx) =>
          for target in set.match_ends(chars, sp, end) {
            if target > sp {
              next.push({
                state: nx,
                slots: t.slots,
                history: t.history,
                rem: target - sp - 1,
              })
            }
          }
        Grapheme(next=nx) =>
          if sp < end {
            let target = st.grapheme_end(sp)
            next.push({
              state: nx,
              slots: t.slots,
              history: t.history,
              rem: target - sp - 1,
            })
          }
        _ => ()
      }
    }
    cur = next
    if (best is Some(_) || anchored_start) && cur.length() == 0 {
      break
    }
    sp = sp + 1
  }
  match best {
    None => None
    Some((_, slots, history)) =>
      Some(build_pike_result(slots, nfa.ngroups, history))
  }
}

///|
fn build_pike_result(
  slots : Array[Int32],
  ngroups : Int32,
  history : Array[(Int32, Int32, Int32)],
) -> MatchResult {
  let spans : Array[(Int32, Int32)] = Array::make(ngroups + 1, (-1, -1))
  let caps : Array[Array[(Int32, Int32)]] = Array::makei(ngroups + 1, _ => [])
  for g in 0..<=ngroups {
    let s = slots[2 * g]
    let e = slots[2 * g + 1]
    if s >= 0 && e >= 0 {
      spans[g] = (s, e)
    }
  }
  if spans[0].0 >= 0 {
    caps[0].push(spans[0])
  }
  for ev in history {
    let (g, s, e) = ev
    if g >= 1 && g <= ngroups {
      caps[g].push((s, e))
    }
  }
  for g in 1..<=ngroups {
    if caps[g].length() == 0 && spans[g].0 >= 0 {
      caps[g].push(spans[g])
    }
  }
  {
    start: slots[0],
    end: slots[1],
    spans,
    captures_history: caps,
    fuzzy: None,
    fuzzy_changes: None,
    marks: [],
    partial: false,
  }
}
