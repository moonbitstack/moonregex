// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Convert a UTF-16 `String` into an array of Unicode scalar code points.
pub fn to_code_points(s : String) -> Array[Int32] {
  let a : Array[Int32] = []
  for c in s {
    a.push(c.to_int())
  }
  a
}

///|
/// Convert a `BytesView` into an array of raw `0..255` byte values.
pub fn bytes_to_codes(data : BytesView) -> Array[Int32] {
  let a : Array[Int32] = Array::make(data.length(), 0)
  for i in 0..<data.length() {
    a[i] = data[i].to_int()
  }
  a
}

///|
fn make_match(
  saves : Array[Int32],
  ngroups : Int32,
  history : Array[(Int32, Int32, Int32)],
  fz : FuzzyOutcome?,
  marks : Array[(String, Int32)],
  partial~ : Bool,
) -> MatchResult {
  let spans : Array[(Int32, Int32)] = Array::make(ngroups + 1, (-1, -1))
  let caps : Array[Array[(Int32, Int32)]] = Array::makei(ngroups + 1, _ => [])
  for g in 0..<=ngroups {
    let s = saves[2 * g]
    let e = saves[2 * g + 1]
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
  let (fuzzy, fuzzy_changes) = match fz {
    None => (None, None)
    Some(o) => (Some((o.sub, o.ins, o.del)), Some((o.subs, o.ins_ch, o.del_ch)))
  }
  {
    start: saves[0],
    end: saves[1],
    spans,
    captures_history: caps,
    fuzzy,
    fuzzy_changes,
    marks: mark_names(marks),
    partial,
  }
}

///|
fn accept_match(
  start : Int32,
  end : Int32,
  ngroups : Int32,
  marks : Array[(String, Int32)],
) -> MatchResult {
  let spans : Array[(Int32, Int32)] = Array::make(ngroups + 1, (-1, -1))
  let caps : Array[Array[(Int32, Int32)]] = Array::makei(ngroups + 1, _ => [])
  spans[0] = (start, end)
  caps[0].push((start, end))
  {
    start,
    end,
    spans,
    captures_history: caps,
    fuzzy: None,
    fuzzy_changes: None,
    marks: mark_names(marks),
    partial: false,
  }
}

///|
fn simple_match(start : Int32, end : Int32) -> MatchResult {
  {
    start,
    end,
    spans: [(start, end)],
    captures_history: [[(start, end)]],
    fuzzy: None,
    fuzzy_changes: None,
    marks: [],
    partial: false,
  }
}

///|
fn mark_names(marks : Array[(String, Int32)]) -> Array[String] {
  let out : Array[String] = []
  for pair in marks {
    out.push(pair.0)
  }
  out
}

///|
fn shift_result(res : MatchResult, delta : Int32) -> MatchResult {
  if delta == 0 {
    return res
  }
  let spans = res.spans.map(pair => {
    if pair.0 >= 0 {
      (pair.0 + delta, pair.1 + delta)
    } else {
      (-1, -1)
    }
  })
  let caps = res.captures_history.map(list => {
    list.map(pair => (pair.0 + delta, pair.1 + delta))
  })
  {
    start: res.start + delta,
    end: res.end + delta,
    spans,
    captures_history: caps,
    fuzzy: res.fuzzy,
    fuzzy_changes: res.fuzzy_changes,
    marks: res.marks,
    partial: res.partial,
  }
}

///|
fn Program::run_anchored_bt(
  self : Program,
  chars : Array[Int32],
  pos : Int32,
  end : Int32,
  require_end : Bool,
  limit : Int32,
  recursion_limit : Int32,
  partial : Bool,
) -> MatchResult? raise @parse.Refused {
  let fz : Array[FuzzyOutcome?] = [None]
  let mat = Matcher::{
    program: self,
    chars,
    len: end,
    pos,
    limit: [limit],
    recurse_limit: [recursion_limit],
    steps: [0],
    recurse: [],
    marks: [],
    attempt: pos,
    must_advance: false,
    require_end,
    graphemes: None,
    partial,
    past_end: [0],
    scratch: [],
    call_depth: [0],
  }
  let init = Array::make(2 * (self.ngroups + 1), -1)
  match mat.run(self.code, 0, pos, init, [], fz) {
    Matched(end=esp, saves~, history~) =>
      if !require_end || esp == end {
        Some(
          make_match(
            saves,
            self.ngroups,
            history,
            fz[0],
            mat.marks,
            partial=mat.past_end[0] > 0,
          ),
        )
      } else {
        None
      }
    Accepted(start~, end=aend) =>
      Some(accept_match(start, aend, self.ngroups, mat.marks))
    _ => None
  }
}
