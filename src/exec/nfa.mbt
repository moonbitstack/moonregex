// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// One state of a compiled Thompson epsilon-NFA.
pub(all) enum NfaState {
  Char(code~ : Int32, next~ : Int32)
  Any(except_newline~ : Bool, next~ : Int32)
  Class(set~ : @prop.CharSet, next~ : Int32)
  Fold(codes~ : Array[Int32], next~ : Int32)
  StringClass(set~ : @prop.StringSet, next~ : Int32)
  Grapheme(next~ : Int32)
  Anchor(kind~ : AnchorKind, next~ : Int32)
  Keep(next~ : Int32)
  /// Priority-ordered epsilon split (`x` tried before `y`).
  Split(x~ : Int32, y~ : Int32)
  /// Loop-header epsilon split for `Repeat` (`x` enters body, `y` exits loop).
  LoopSplit(x~ : Int32, y~ : Int32)
  Save(slot~ : Int32, next~ : Int32)
  Match(pattern_id~ : Int32)
}

///|
/// Flat Thompson epsilon-NFA usable by Tagged PikeVM, Lazy Hybrid DFA,
/// `RegexSet`, `BytesPattern`, and `StreamMatcher`.
pub struct LinearNfa {
  states : Array[NfaState]
  start : Int32
  ngroups : Int32
  pattern_count : Int32
  has_captures : Bool
}

///|
/// Number of NFA states.
pub fn LinearNfa::state_count(self : LinearNfa) -> Int32 {
  self.states.length()
}

///|
priv struct NfaBuilder {
  states : Array[NfaState]
  max_states : Int32
  mut overflow : Bool
}

///|
fn NfaBuilder::new(max_states : Int32) -> NfaBuilder {
  { states: [], max_states, overflow: false, }
}

///|
fn NfaBuilder::add(self : NfaBuilder, st : NfaState) -> Int32 {
  let id = self.states.length()
  if id >= self.max_states {
    self.overflow = true
    return id - 1
  }
  self.states.push(st)
  id
}

///|
fn node_is_nullable(node : @parse.Node) -> Bool {
  match node {
    @parse.Empty | @parse.Anchor(_) | @parse.Keep => true
    @parse.Char(_) | @parse.Any(_) | @parse.Class(_) | @parse.Grapheme => false
    @parse.Fold(fold~) => fold.length() == 0
    @parse.StringClass(set~) => set.contains("")
    @parse.Seq(items~) => {
      for item in items {
        if !node_is_nullable(item) {
          return false
        }
      }
      true
    }
    @parse.Alt(items~) => {
      for item in items {
        if node_is_nullable(item) {
          return true
        }
      }
      false
    }
    @parse.Repeat(node=inner, min~, ..) => min == 0 || node_is_nullable(inner)
    @parse.Group(node=inner, ..) => node_is_nullable(inner)
    _ => false
  }
}

///|
fn node_has_group(node : @parse.Node) -> Bool {
  match node {
    @parse.Group(..) => true
    @parse.Seq(items~) | @parse.Alt(items~) => {
      for item in items {
        if node_has_group(item) {
          return true
        }
      }
      false
    }
    @parse.Repeat(node=inner, ..) => node_has_group(inner)
    _ => false
  }
}

///|
fn NfaBuilder::emit(
  self : NfaBuilder,
  node : @parse.Node,
  cont : Int32,
  keep_saves : Bool,
) -> Int32 {
  if self.overflow {
    return cont
  }
  match node {
    @parse.Empty => cont
    @parse.Char(code~) => self.add(Char(code~, next=cont))
    @parse.Fold(fold~) => self.add(Fold(codes=to_code_points(fold), next=cont))
    @parse.Any(dotall~) => self.add(Any(except_newline=!dotall, next=cont))
    @parse.Class(set~) => self.add(Class(set~, next=cont))
    @parse.StringClass(set~) => self.add(StringClass(set~, next=cont))
    @parse.Grapheme => self.add(Grapheme(next=cont))
    @parse.Anchor(anchor~) =>
      self.add(Anchor(kind=anchor_to_kind(anchor), next=cont))
    @parse.Keep => self.add(Keep(next=cont))
    @parse.Seq(items~) => {
      let mut next = cont
      let mut i = items.length() - 1
      while i >= 0 {
        next = self.emit(items[i], next, keep_saves)
        i = i - 1
      }
      next
    }
    @parse.Alt(items~) => {
      if items.length() == 0 {
        return cont
      }
      let mut cur = self.emit(items[items.length() - 1], cont, keep_saves)
      let mut i = items.length() - 2
      while i >= 0 {
        let left = self.emit(items[i], cont, keep_saves)
        cur = self.add(Split(x=left, y=cur))
        i = i - 1
      }
      cur
    }
    @parse.Group(slot~, node=inner) =>
      if keep_saves {
        let after = self.add(Save(slot=2 * slot + 1, next=cont))
        let body = self.emit(inner, after, keep_saves)
        self.add(Save(slot=2 * slot, next=body))
      } else {
        self.emit(inner, cont, keep_saves)
      }
    @parse.Repeat(node=inner, min~, max~, greedy~) =>
      self.emit_repeat(inner, min, max, greedy, cont, keep_saves)
    _ => {
      self.overflow = true
      cont
    }
  }
}

///|
fn NfaBuilder::emit_repeat(
  self : NfaBuilder,
  inner : @parse.Node,
  min : Int32,
  max : Int32?,
  greedy : Bool,
  cont : Int32,
  keep_saves : Bool,
) -> Int32 {
  let mut tail = cont
  match max {
    None => {
      let split_id = self.add(Split(x=cont, y=cont))
      let body = self.emit(inner, split_id, keep_saves)
      let use_loop = greedy &&
        keep_saves &&
        node_is_nullable(inner) &&
        node_has_group(inner)
      self.states[split_id] = if use_loop {
        LoopSplit(x=body, y=cont)
      } else if greedy {
        Split(x=body, y=cont)
      } else {
        Split(x=cont, y=body)
      }
      tail = split_id
    }
    Some(m) => {
      let more = m - min
      for _ in 0..<more {
        let body = self.emit(inner, tail, keep_saves)
        tail = if greedy {
          self.add(Split(x=body, y=tail))
        } else {
          self.add(Split(x=tail, y=body))
        }
      }
    }
  }
  for _ in 0..<min {
    tail = self.emit(inner, tail, keep_saves)
  }
  tail
}

///|
/// Compile a single linear AST into a `LinearNfa`.
pub fn compile_nfa(
  ast : @parse.Ast,
  pattern_id~ : Int32 = 0,
  max_states~ : Int32 = 100000,
  keep_saves~ : Bool = true,
) -> LinearNfa? {
  let b = NfaBuilder::new(max_states)
  let m = b.add(Match(pattern_id~))
  let end_save = if keep_saves { b.add(Save(slot=1, next=m)) } else { m }
  let body = b.emit(ast.root(), end_save, keep_saves)
  let start = if keep_saves { b.add(Save(slot=0, next=body)) } else { body }
  if b.overflow {
    None
  } else {
    Some({
      states: b.states,
      start,
      ngroups: ast.groups(),
      pattern_count: 1,
      has_captures: keep_saves,
    })
  }
}

///|
/// Compile multiple linear ASTs into a single union `LinearNfa` for single-pass
/// `RegexSet` matching (with `Match(pattern_id=i)` per pattern).
pub fn compile_nfa_set(
  asts : Array[@parse.Ast],
  max_states~ : Int32 = 200000,
) -> LinearNfa? {
  if asts.length() == 0 {
    return Some({
      states: [],
      start: -1,
      ngroups: 0,
      pattern_count: 0,
      has_captures: false,
    })
  }
  let b = NfaBuilder::new(max_states)
  let starts : Array[Int32] = []
  for idx, ast in asts {
    let m = b.add(Match(pattern_id=idx))
    let entry = b.emit(ast.root(), m, false)
    starts.push(entry)
    if b.overflow {
      return None
    }
  }
  let root = build_balanced_split(b, starts, 0, starts.length())
  if b.overflow {
    None
  } else {
    Some({
      states: b.states,
      start: root,
      ngroups: 0,
      pattern_count: asts.length(),
      has_captures: false,
    })
  }
}

///|
fn build_balanced_split(
  b : NfaBuilder,
  starts : Array[Int32],
  lo : Int32,
  hi : Int32,
) -> Int32 {
  if hi - lo == 1 {
    return starts[lo]
  }
  let mid = (lo + hi) / 2
  let left = build_balanced_split(b, starts, lo, mid)
  let right = build_balanced_split(b, starts, mid, hi)
  b.add(Split(x=left, y=right))
}
