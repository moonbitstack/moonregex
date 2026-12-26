// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Aho-Corasick (1975) deterministic multi-literal automaton for prefiltering
/// large sets of literal prefixes.
pub struct AcAutomaton {
  edges : Array[Array[(Int32, Int32)]]
  fail : Array[Int32]
  match_len : Array[Int32]
}

///|
fn AcAutomaton::build(needles : Array[Array[Int32]]) -> AcAutomaton {
  let edges : Array[Array[(Int32, Int32)]] = [[]]
  let fail : Array[Int32] = [0]
  let match_len : Array[Int32] = [0]
  for needle in needles {
    if needle.length() == 0 {
      continue
    }
    let mut cur = 0
    for cp in needle {
      let mut next = -1
      for pair in edges[cur] {
        if pair.0 == cp {
          next = pair.1
          break
        }
      }
      if next < 0 {
        next = edges.length()
        edges.push([])
        fail.push(0)
        match_len.push(0)
        edges[cur].push((cp, next))
      }
      cur = next
    }
    if match_len[cur] == 0 || needle.length() < match_len[cur] {
      match_len[cur] = needle.length()
    }
  }
  let queue : Array[Int32] = []
  for pair in edges[0] {
    fail[pair.1] = 0
    queue.push(pair.1)
  }
  let mut head = 0
  while head < queue.length() {
    let u = queue[head]
    head = head + 1
    for pair in edges[u] {
      let (ch, v) = pair
      queue.push(v)
      let mut f = fail[u]
      while f != 0 && ac_goto(edges[f], ch) < 0 {
        f = fail[f]
      }
      let g = ac_goto(edges[f], ch)
      fail[v] = if g >= 0 { g } else { 0 }
      let flen = match_len[fail[v]]
      if flen > 0 && (match_len[v] == 0 || flen < match_len[v]) {
        match_len[v] = flen
      }
    }
  }
  { edges, fail, match_len, }
}

///|
fn ac_goto(row : Array[(Int32, Int32)], ch : Int32) -> Int32 {
  for pair in row {
    if pair.0 == ch {
      return pair.1
    }
  }
  -1
}

///|
fn AcAutomaton::find_first(
  self : AcAutomaton,
  chars : Array[Int32],
  from : Int32,
  end : Int32,
) -> Int32? {
  let mut state = 0
  for i = from; i < end; i = i + 1 {
    let ch = chars[i]
    while state != 0 && ac_goto(self.edges[state], ch) < 0 {
      state = self.fail[state]
    }
    let g = ac_goto(self.edges[state], ch)
    state = if g >= 0 { g } else { 0 }
    if self.match_len[state] > 0 {
      let start = i + 1 - self.match_len[state]
      return Some(if start < from { from } else { start })
    }
  }
  None
}

///|
fn AcAutomaton::find_first_bytes(
  self : AcAutomaton,
  data : BytesView,
  from : Int32,
  end : Int32,
) -> Int32? {
  let mut state = 0
  for i = from; i < end; i = i + 1 {
    let ch = data[i].to_int()
    while state != 0 && ac_goto(self.edges[state], ch) < 0 {
      state = self.fail[state]
    }
    let g = ac_goto(self.edges[state], ch)
    state = if g >= 0 { g } else { 0 }
    if self.match_len[state] > 0 {
      let start = i + 1 - self.match_len[state]
      return Some(if start < from { from } else { start })
    }
  }
  None
}

///|
/// Bit-parallel Teddy nibble-mask prefilter (Hyperscan / Rust aho-corasick
/// style) filtering up to 64 literal prefixes in $O(1)$ per character using
/// low/high 4-bit nibble masks packed into 64-bit bitmasks.
pub struct TeddyFilter {
  needles : Array[Array[Int32]]
  low_mask : Array[UInt64]
  high_mask : Array[UInt64]
  min_len : Int32
}

///|
fn TeddyFilter::build(needles : Array[Array[Int32]]) -> TeddyFilter {
  let low_mask : Array[UInt64] = Array::make(16, 0UL)
  let high_mask : Array[UInt64] = Array::make(16, 0UL)
  let mut min_len = 0x7FFFFFFF
  for idx, needle in needles {
    if needle.length() < min_len {
      min_len = needle.length()
    }
    let first = needle[0]
    let lo = first & 0xF
    let hi = (first >> 4) & 0xF
    let bit = 1UL << idx
    low_mask[lo] = low_mask[lo] | bit
    high_mask[hi] = high_mask[hi] | bit
  }
  { needles, low_mask, high_mask, min_len, }
}

///|
/// Scan `chars[from..end)` for the earliest candidate matching any Teddy needle.
pub fn TeddyFilter::find_next(
  self : TeddyFilter,
  chars : Array[Int32],
  from : Int32,
  end : Int32,
) -> Int32? {
  let limit = end - self.min_len
  for i = from; i <= limit; i = i + 1 {
    let c = chars[i]
    let cand = self.low_mask[c & 0xF] & self.high_mask[(c >> 4) & 0xF]
    if cand != 0UL {
      let mut mask = cand
      let mut idx = 0
      while mask != 0UL {
        if (mask & 1UL) != 0UL {
          let needle = self.needles[idx]
          if i + needle.length() <= end && matches_at(chars, i, needle) {
            return Some(i)
          }
        }
        mask = mask >> 1
        idx = idx + 1
      }
    }
  }
  None
}

///|
fn TeddyFilter::find_next_bytes(
  self : TeddyFilter,
  data : BytesView,
  from : Int32,
  end : Int32,
) -> Int32? {
  let limit = end - self.min_len
  for i = from; i <= limit; i = i + 1 {
    let c = data[i].to_int()
    let cand = self.low_mask[c & 0xF] & self.high_mask[(c >> 4) & 0xF]
    if cand != 0UL {
      let mut mask = cand
      let mut idx = 0
      while mask != 0UL {
        if (mask & 1UL) != 0UL {
          let needle = self.needles[idx]
          if i + needle.length() <= end && matches_bytes_at(data, i, needle) {
            return Some(i)
          }
        }
        mask = mask >> 1
        idx = idx + 1
      }
    }
  }
  None
}

///|
fn matches_at(chars : Array[Int32], at : Int32, needle : Array[Int32]) -> Bool {
  for j = 0; j < needle.length(); j = j + 1 {
    if chars[at + j] != needle[j] {
      return false
    }
  }
  true
}

///|
fn matches_bytes_at(
  data : BytesView,
  at : Int32,
  needle : Array[Int32],
) -> Bool {
  for j = 0; j < needle.length(); j = j + 1 {
    if data[at + j].to_int() != needle[j] {
      return false
    }
  }
  true
}
