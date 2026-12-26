// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// The edits a fuzzy match made, reconstructed from the winning alignment.
priv struct FuzzyOutcome {
  end : Int32
  cost : Int32
  sub : Int32
  ins : Int32
  del : Int32
  subs : Array[(Int32, Int32)]
  ins_ch : Array[(Int32, Int32)]
  del_ch : Array[(Int32, Int32)]
}

///|
fn flatten_literal(node : @parse.Node) -> Array[@prop.CharSet]? {
  match node {
    @parse.Char(code=c) => Some([@prop.CharSet::single(c)])
    @parse.Class(set~) => Some([set])
    @parse.Group(node=inner, ..) => flatten_literal(inner)
    @parse.Seq(items~) => {
      let out : Array[@prop.CharSet] = []
      for it in items {
        match flatten_literal(it) {
          Some(set) =>
            for s in set {
              out.push(s)
            }
          None => return None
        }
      }
      Some(out)
    }
    _ => None
  }
}

///|
fn fuzzy_params(
  spec : @parse.FuzzySpec,
) -> (Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32)? {
  let has_any = spec.errors is Some(_) ||
    spec.insertions is Some(_) ||
    spec.deletions is Some(_) ||
    spec.substitutions is Some(_) ||
    spec.cost is Some(_)
  if !has_any {
    return None
  }
  let (wi, wd, ws, max_cost) = match spec.cost {
    Some((a, b, c)) =>
      (a, b, c, spec.max_cost.unwrap_or(spec.errors.unwrap_or(1)))
    None => (1, 1, 1, -1)
  }
  let cap_base = if max_cost >= 0 { max_cost } else { spec.errors.unwrap_or(0) }
  let (ins, del, sub, err) = match spec.errors {
    Some(e) =>
      (
        spec.insertions.unwrap_or(e),
        spec.deletions.unwrap_or(e),
        spec.substitutions.unwrap_or(e),
        e,
      )
    None =>
      if max_cost >= 0 {
        (
          spec.insertions.unwrap_or(
            if wi > 0 {
              cap_base / wi
            } else {
              cap_base
            },
          ),
          spec.deletions.unwrap_or(
            if wd > 0 {
              cap_base / wd
            } else {
              cap_base
            },
          ),
          spec.substitutions.unwrap_or(
            if ws > 0 {
              cap_base / ws
            } else {
              cap_base
            },
          ),
          -1,
        )
      } else {
        (
          spec.insertions.unwrap_or(0),
          spec.deletions.unwrap_or(0),
          spec.substitutions.unwrap_or(0),
          -1,
        )
      }
  }
  Some((ins, del, sub, err, wi, wd, ws, max_cost))
}

///|
/// Bit-parallel Myers (1999) Levenshtein edit distance between `pattern` (length
/// `<= 64`) and `text` in $O(|text|)$ 64-bit bit-vector operations.
pub fn myers_edit_distance(pattern : StringView, text : StringView) -> Int32 {
  let pat : Array[Int32] = []
  for c in pattern {
    pat.push(c.to_int())
  }
  let txt : Array[Int32] = []
  for c in text {
    txt.push(c.to_int())
  }
  let m = pat.length()
  let n = txt.length()
  if m == 0 {
    return n
  }
  if n == 0 {
    return m
  }
  if m > 64 {
    return fallback_edit_distance(pat, txt)
  }
  let mut pv : UInt64 = 0xFFFFFFFFFFFFFFFFUL
  let mut mv : UInt64 = 0UL
  let mut score = m
  let high_bit = 1UL << (m - 1)
  for ti = 0; ti < n; ti = ti + 1 {
    let ch = txt[ti]
    let mut eq : UInt64 = 0UL
    for j = 0; j < m; j = j + 1 {
      if pat[j] == ch {
        eq = eq | (1UL << j)
      }
    }
    let xv = eq | mv
    let xh = (((eq & pv) + pv) ^ pv) | eq
    let mut ph = mv | (xh | pv).lnot()
    let mut mh = pv & xh
    if (ph & high_bit) != 0UL {
      score = score + 1
    } else if (mh & high_bit) != 0UL {
      score = score - 1
    }
    ph = (ph << 1) | 1UL
    mh = mh << 1
    pv = mh | (xv | ph).lnot()
    mv = ph & xv
  }
  score
}

///|
fn fallback_edit_distance(pat : Array[Int32], txt : Array[Int32]) -> Int32 {
  let m = pat.length()
  let n = txt.length()
  let mut prev = Array::makei(m + 1, i => i)
  for ti = 0; ti < n; ti = ti + 1 {
    let cur = Array::make(m + 1, 0)
    cur[0] = ti + 1
    for pi = 0; pi < m; pi = pi + 1 {
      let cost = if pat[pi] == txt[ti] { 0 } else { 1 }
      let a = prev[pi] + cost
      let b = prev[pi + 1] + 1
      let c = cur[pi] + 1
      let ab = if a < b { a } else { b }
      cur[pi + 1] = if ab < c { ab } else { c }
    }
    prev = cur
  }
  prev[m]
}

///|
/// Fast Myers (1999) bit-vector filter: returns `false` if no prefix of
/// `chars[sp..sp+max_ti)` can match `target` within unweighted `err_cap` edits.
fn myers_prefix_possible(
  chars : Array[Int32],
  sp : Int32,
  max_ti : Int32,
  target : Array[@prop.CharSet],
  err_cap : Int32,
) -> Bool {
  let m = target.length()
  if m == 0 || m > 64 || err_cap < 0 || m <= err_cap {
    return true
  }
  let mut pv : UInt64 = 0xFFFFFFFFFFFFFFFFUL
  let mut mv : UInt64 = 0UL
  let mut score = m
  let high_bit = 1UL << (m - 1)
  for ti = 0; ti < max_ti; ti = ti + 1 {
    let ch = chars[sp + ti]
    let mut eq : UInt64 = 0UL
    for j = 0; j < m; j = j + 1 {
      if target[j].contains(ch) {
        eq = eq | (1UL << j)
      }
    }
    let xv = eq | mv
    let xh = (((eq & pv) + pv) ^ pv) | eq
    let mut ph = mv | (xh | pv).lnot()
    let mut mh = pv & xh
    if (ph & high_bit) != 0UL {
      score = score + 1
    } else if (mh & high_bit) != 0UL {
      score = score - 1
    }
    if score <= err_cap {
      return true
    }
    ph = (ph << 1) | 1UL
    mh = mh << 1
    pv = mh | (xv | ph).lnot()
    mv = ph & xv
  }
  false
}

///|
fn imax3(a : Int32, b : Int32, c : Int32) -> Int32 {
  let ab = if a > b { a } else { b }
  if ab > c {
    ab
  } else {
    c
  }
}
