// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Alphabet equivalence classes compressing `[0, 0x10FFFF]` into dense class
/// IDs for Lazy Hybrid DFA transition tables.
pub struct CharClasses {
  ascii : Array[Int32]
  boundaries : Array[Int32]
  class_ids : Array[Int32]
  num_classes : Int32
  representatives : Array[Int32]
}

///|
/// Map a code point or byte to its equivalence class ID in $O(1)$ for ASCII
/// and $O(\log K)$ for non-ASCII.
pub fn CharClasses::classify(self : CharClasses, cp : Int32) -> Int32 {
  if cp >= 0 && cp < 128 {
    return self.ascii[cp]
  }
  let mut lo = 0
  let mut hi = self.boundaries.length() - 1
  while lo <= hi {
    let mid = (lo + hi) / 2
    if self.boundaries[mid] <= cp {
      lo = mid + 1
    } else {
      hi = mid - 1
    }
  }
  let idx = if hi < 0 { 0 } else { hi }
  self.class_ids[idx]
}

///|
/// Build the reversed NFA (edges inverted, Match <-> Start) for reverse DFA
/// start-boundary location.
pub fn LinearNfa::reverse(self : LinearNfa) -> LinearNfa {
  let n = self.states.length()
  let rev_states : Array[NfaState] = []
  let incoming : Array[Array[Int32]] = Array::makei(n, _ => [])
  let match_nodes : Array[Int32] = []
  for i in 0..<n {
    match self.states[i] {
      Char(next~, ..)
      | Any(next~, ..)
      | Class(next~, ..)
      | Fold(next~, ..)
      | StringClass(next~, ..)
      | Grapheme(next~)
      | Anchor(next~, ..)
      | Keep(next~)
      | Save(next~, ..) => incoming[next].push(i)
      Split(x~, y~) | LoopSplit(x~, y~) => {
        incoming[x].push(i)
        incoming[y].push(i)
      }
      Match(_) => match_nodes.push(i)
    }
  }
  let out_entry : Array[Int32] = Array::make(n, -1)
  for _ in 0..<n {
    rev_states.push(Match(pattern_id=-1))
  }
  for i in 0..<n {
    let preds = incoming[i]
    let target = if i == self.start {
      let m_id = rev_states.length()
      rev_states.push(Match(pattern_id=0))
      if preds.length() == 0 {
        m_id
      } else {
        let mut cur = m_id
        for p in preds {
          let next_id = rev_states.length()
          rev_states.push(Split(x=p, y=cur))
          cur = next_id
        }
        cur
      }
    } else if preds.length() == 0 {
      -1
    } else {
      let mut cur = preds[preds.length() - 1]
      let mut k = preds.length() - 2
      while k >= 0 {
        let s = rev_states.length()
        rev_states.push(Split(x=preds[k], y=cur))
        cur = s
        k = k - 1
      }
      cur
    }
    out_entry[i] = target
  }
  for i in 0..<n {
    let next = out_entry[i]
    rev_states[i] = if next < 0 {
      Match(pattern_id=-1)
    } else {
      match self.states[i] {
        Char(code~, ..) => Char(code~, next~)
        Any(except_newline~, ..) => Any(except_newline~, next~)
        Class(set~, ..) => Class(set~, next~)
        _ => Split(x=next, y=next)
      }
    }
  }
  let rev_start = if match_nodes.length() == 0 {
    -1
  } else {
    let mut cur = out_entry[match_nodes[match_nodes.length() - 1]]
    let mut k = match_nodes.length() - 2
    while k >= 0 {
      let s = rev_states.length()
      rev_states.push(Split(x=out_entry[match_nodes[k]], y=cur))
      cur = s
      k = k - 1
    }
    cur
  }
  {
    states: rev_states,
    start: rev_start,
    ngroups: 0,
    pattern_count: 1,
    has_captures: false,
  }
}

///|
/// Partition `[0, 0x10FFFF]` into minimal equivalence classes for `nfa`.
pub fn build_char_classes(nfa : LinearNfa) -> CharClasses {
  let cuts : Array[Int32] = [0, 0x110000]
  for st in nfa.states {
    match st {
      Char(code~, ..) => {
        cuts.push(code)
        if code + 1 <= 0x110000 {
          cuts.push(code + 1)
        }
      }
      Any(except_newline=true, ..) => {
        cuts.push(10)
        cuts.push(11)
      }
      Class(set~, ..) =>
        for range in set.ranges() {
          cuts.push(range.0)
          if range.1 + 1 <= 0x110000 {
            cuts.push(range.1 + 1)
          }
        }
      _ => ()
    }
  }
  cuts.sort_by((a, b) => a - b)
  let boundaries : Array[Int32] = []
  let class_ids : Array[Int32] = []
  let representatives : Array[Int32] = []
  let mut prev = -1
  let mut cls = 0
  for c in cuts {
    if c == prev || c >= 0x110000 {
      continue
    }
    prev = c
    boundaries.push(c)
    class_ids.push(cls)
    representatives.push(c)
    cls = cls + 1
  }
  let ascii : Array[Int32] = Array::make(128, 0)
  for cp in 0..<128 {
    let mut lo = 0
    let mut hi = boundaries.length() - 1
    while lo <= hi {
      let mid = (lo + hi) / 2
      if boundaries[mid] <= cp {
        lo = mid + 1
      } else {
        hi = mid - 1
      }
    }
    ascii[cp] = class_ids[if hi < 0 { 0 } else { hi }]
  }
  { ascii, boundaries, class_ids, num_classes: cls, representatives, }
}
