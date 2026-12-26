// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Fast prefix literal filter skipping irrelevant haystack spans before
/// invoking Lazy DFA or Tagged PikeVM.
pub enum PrefilterKind {
  NoFilter
  SingleChar(code~ : Int32)
  ExactLit(codes~ : Array[Int32])
  Teddy(filter~ : TeddyFilter)
  AhoCorasick(automaton~ : AcAutomaton)
}

///|
/// Compiled literal prefix filter paired with exact-match metadata.
pub struct Prefilter {
  kind : PrefilterKind
  exact : Bool
  exact_len : Int32
}

///|
/// An inactive prefilter.
pub fn Prefilter::none() -> Prefilter {
  { kind: NoFilter, exact: false, exact_len: 0, }
}

///|
/// Whether the prefilter can skip non-matching spans.
pub fn Prefilter::is_active(self : Prefilter) -> Bool {
  !(self.kind is NoFilter)
}

///|
/// Whether a prefilter hit alone is a complete match (whole pattern is literal).
pub fn Prefilter::is_exact(self : Prefilter) -> Bool {
  self.exact
}

///|
/// Build a prefilter directly from extracted literal prefix sequences.
pub fn Prefilter::from_literals(
  literals : Array[Array[Int32]],
  exact~ : Bool = false,
) -> Prefilter {
  if literals.length() == 0 {
    return Prefilter::none()
  }
  for lit in literals {
    if lit.length() == 0 {
      return Prefilter::none()
    }
  }
  if literals.length() == 1 {
    let lit = literals[0]
    if lit.length() == 1 {
      return { kind: SingleChar(code=lit[0]), exact, exact_len: 1, }
    }
    return { kind: ExactLit(codes=lit), exact, exact_len: lit.length(), }
  }
  if literals.length() <= 64 {
    return {
      kind: Teddy(filter=TeddyFilter::build(literals)),
      exact: false,
      exact_len: 0,
    }
  }
  {
    kind: AhoCorasick(automaton=AcAutomaton::build(literals)),
    exact: false,
    exact_len: 0,
  }
}

///|
/// Extract guaranteed prefix literals from a parsed AST.
pub fn Prefilter::extract(ast : @parse.Ast) -> Prefilter {
  let (lits, exact) = extract_node_prefixes(ast.root(), 16)
  Prefilter::from_literals(
    lits,
    exact=exact && lits.length() == 1 && ast.groups() == 0,
  )
}

///|
fn extract_node_prefixes(
  node : @parse.Node,
  max_alts : Int32,
) -> (Array[Array[Int32]], Bool) {
  match node {
    @parse.Char(code~) => ([[code]], true)
    @parse.Class(set~) => {
      let out : Array[Array[Int32]] = []
      for range in set.ranges() {
        let (lo, hi) = range
        if hi - lo + 1 + out.length() > max_alts {
          return ([], false)
        }
        for cp in lo..<=hi {
          out.push([cp])
        }
      }
      (out, true)
    }
    @parse.Seq(items~) => {
      if items.length() == 0 {
        return ([], false)
      }
      let mut acc : Array[Array[Int32]] = [[]]
      let mut all_exact = true
      for item in items {
        let (part, ex) = extract_node_prefixes(item, max_alts)
        if part.length() == 0 || acc.length() * part.length() > max_alts {
          all_exact = false
          break
        }
        let next : Array[Array[Int32]] = []
        for a in acc {
          for b in part {
            next.push(a + b)
          }
        }
        acc = next
        if !ex {
          all_exact = false
          break
        }
      }
      if acc.length() == 1 && acc[0].length() == 0 {
        ([], false)
      } else {
        (acc, all_exact)
      }
    }
    @parse.Alt(items~) => {
      let out : Array[Array[Int32]] = []
      let mut all_exact = true
      for item in items {
        let (part, ex) = extract_node_prefixes(item, max_alts)
        if part.length() == 0 || out.length() + part.length() > max_alts {
          return ([], false)
        }
        for p in part {
          out.push(p)
        }
        if !ex {
          all_exact = false
        }
      }
      (out, all_exact)
    }
    @parse.Group(node=inner, ..) => extract_node_prefixes(inner, max_alts)
    @parse.Repeat(node=inner, min~, max~, ..) =>
      if min >= 1 {
        let (part, ex) = extract_node_prefixes(inner, max_alts)
        (part, ex && min == 1 && max == Some(1))
      } else {
        ([], false)
      }
    _ => ([], false)
  }
}

///|
/// Find the earliest candidate position in `chars[from..end)` or `None`.
pub fn Prefilter::find_next(
  self : Prefilter,
  chars : Array[Int32],
  from : Int32,
  end : Int32,
) -> Int32? {
  match self.kind {
    NoFilter => Some(from)
    SingleChar(code~) => {
      for i = from; i < end; i = i + 1 {
        if chars[i] == code {
          return Some(i)
        }
      }
      None
    }
    ExactLit(codes~) => {
      let m = codes.length()
      if m == 0 || end - from < m {
        return None
      }
      let first = codes[0]
      let last = codes[m - 1]
      let limit = end - m
      for i = from; i <= limit; i = i + 1 {
        if chars[i] == first &&
          chars[i + m - 1] == last &&
          matches_at(chars, i, codes) {
          return Some(i)
        }
      }
      None
    }
    Teddy(filter~) => filter.find_next(chars, from, end)
    AhoCorasick(automaton~) => automaton.find_first(chars, from, end)
  }
}

///|
/// Find the earliest candidate byte offset in `data[from..end)` or `None`.
pub fn Prefilter::find_next_bytes(
  self : Prefilter,
  data : BytesView,
  from : Int32,
  end : Int32,
) -> Int32? {
  match self.kind {
    NoFilter => Some(from)
    SingleChar(code~) => {
      for i = from; i < end; i = i + 1 {
        if data[i].to_int() == code {
          return Some(i)
        }
      }
      None
    }
    ExactLit(codes~) => {
      let m = codes.length()
      if m == 0 || end - from < m {
        return None
      }
      let first = codes[0]
      let last = codes[m - 1]
      let limit = end - m
      for i = from; i <= limit; i = i + 1 {
        if data[i].to_int() == first &&
          data[i + m - 1].to_int() == last &&
          matches_bytes_at(data, i, codes) {
          return Some(i)
        }
      }
      None
    }
    Teddy(filter~) => filter.find_next_bytes(data, from, end)
    AhoCorasick(automaton~) => automaton.find_first_bytes(data, from, end)
  }
}
