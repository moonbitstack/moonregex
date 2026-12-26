// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Solve weighted/capped fuzzy alignment for a literal/class sequence,
/// returning all valid `FuzzyOutcome` endpoints ordered by `(cost, -end)`.
fn fuzzy_lit_candidates(
  chars : Array[Int32],
  sp : Int32,
  len : Int32,
  target : Array[@prop.CharSet],
  ins_cap : Int32,
  del_cap : Int32,
  sub_cap : Int32,
  err_cap : Int32,
  w_ins : Int32,
  w_del : Int32,
  w_sub : Int32,
  max_cost : Int32,
) -> Array[FuzzyOutcome] {
  let m = target.length()
  if m == 0 {
    return [
      {
        end: sp,
        cost: 0,
        sub: 0,
        ins: 0,
        del: 0,
        subs: [],
        ins_ch: [],
        del_ch: [],
      },
    ]
  }
  if m > 64 || ins_cap > 32 || del_cap > 32 || sub_cap > 32 {
    return []
  }
  let avail = len - sp
  if avail < 0 {
    return []
  }
  let max_ti = if avail < m + ins_cap { avail } else { m + ins_cap }
  if max_cost < 0 &&
    err_cap >= 0 &&
    w_ins == 1 &&
    w_del == 1 &&
    w_sub == 1 &&
    !myers_prefix_possible(chars, sp, max_ti, target, err_cap) {
    return []
  }
  let dl1 = del_cap + 1
  let sl1 = sub_cap + 1
  let pack = fn(ins : Int32, del : Int32, sub : Int32) -> Int32 {
    (ins * dl1 + del) * sl1 + sub
  }
  let unpack = fn(st : Int32) -> (Int32, Int32, Int32) {
    let sub0 = st % sl1
    let rem = st / sl1
    (rem / dl1, rem % dl1, sub0)
  }
  let better = fn(a : Int32, b : Int32) -> Bool {
    let (ai, ad, as_) = unpack(a)
    let (bi, bd, bs) = unpack(b)
    let ca = ai * w_ins + ad * w_del + as_ * w_sub
    let cb = bi * w_ins + bd * w_del + bs * w_sub
    if ca != cb {
      ca < cb
    } else {
      a < b
    }
  }
  let cells : Array[Array[Int32]] = Array::makei(max_ti + 1, _ => {
    Array::make(m + 1, -1)
  })
  let back : Array[Array[Int32]] = Array::makei(max_ti + 1, _ => {
    Array::make(m + 1, 0)
  })
  cells[0][0] = pack(0, 0, 0)
  back[0][0] = 1
  for ti = 0; ti <= max_ti; ti = ti + 1 {
    for pi = 0; pi <= m; pi = pi + 1 {
      let st = cells[ti][pi]
      if st < 0 {
        continue
      }
      let (ins0, del0, sub0) = unpack(st)
      let cur_err = ins0 + del0 + sub0
      let cur_cost = ins0 * w_ins + del0 * w_del + sub0 * w_sub
      let can_e = err_cap < 0 || cur_err + 1 <= err_cap
      if pi < m {
        if ti < max_ti {
          if target[pi].contains(chars[sp + ti]) {
            let cand = cells[ti + 1][pi + 1]
            if cand < 0 || better(st, cand) {
              cells[ti + 1][pi + 1] = st
              back[ti + 1][pi + 1] = 2
            }
          } else if sub0 < sub_cap &&
            can_e &&
            (max_cost < 0 || cur_cost + w_sub <= max_cost) {
            let ns = pack(ins0, del0, sub0 + 1)
            let cand = cells[ti + 1][pi + 1]
            if cand < 0 || better(ns, cand) {
              cells[ti + 1][pi + 1] = ns
              back[ti + 1][pi + 1] = 3
            }
          }
          if ins0 < ins_cap &&
            can_e &&
            (max_cost < 0 || cur_cost + w_ins <= max_cost) {
            let ns = pack(ins0 + 1, del0, sub0)
            let cand = cells[ti + 1][pi]
            if cand < 0 || better(ns, cand) {
              cells[ti + 1][pi] = ns
              back[ti + 1][pi] = 4
            }
          }
        }
        if del0 < del_cap &&
          can_e &&
          (max_cost < 0 || cur_cost + w_del <= max_cost) {
          let ns = pack(ins0, del0 + 1, sub0)
          let cand = cells[ti][pi + 1]
          if cand < 0 || better(ns, cand) {
            cells[ti][pi + 1] = ns
            back[ti][pi + 1] = 5
          }
        }
      } else if ti < max_ti &&
        ins0 < ins_cap &&
        can_e &&
        (max_cost < 0 || cur_cost + w_ins <= max_cost) {
        let ns = pack(ins0 + 1, del0, sub0)
        let cand = cells[ti + 1][pi]
        if cand < 0 || better(ns, cand) {
          cells[ti + 1][pi] = ns
          back[ti + 1][pi] = 4
        }
      }
    }
  }
  collect_lit_outcomes(
    cells, back, sp, max_ti, m, err_cap, w_ins, w_del, w_sub, max_cost, unpack,
  )
}

///|
fn collect_lit_outcomes(
  cells : Array[Array[Int32]],
  back : Array[Array[Int32]],
  sp : Int32,
  max_ti : Int32,
  m : Int32,
  err_cap : Int32,
  w_ins : Int32,
  w_del : Int32,
  w_sub : Int32,
  max_cost : Int32,
  unpack : (Int32) -> (Int32, Int32, Int32),
) -> Array[FuzzyOutcome] {
  let outcomes : Array[FuzzyOutcome] = []
  let mut t = max_ti
  while t >= 0 {
    let st = cells[t][m]
    if st >= 0 {
      let (i, d, s) = unpack(st)
      let c = i * w_ins + d * w_del + s * w_sub
      if (err_cap < 0 || i + d + s <= err_cap) &&
        (max_cost < 0 || c <= max_cost) {
        let subs : Array[(Int32, Int32)] = []
        let ins_ch : Array[(Int32, Int32)] = []
        let del_ch : Array[(Int32, Int32)] = []
        let mut cti = t
        let mut cpi = m
        while cti > 0 || cpi > 0 {
          match back[cti][cpi] {
            2 => {
              cti = cti - 1
              cpi = cpi - 1
            }
            3 => {
              subs.push((sp + cti, cpi))
              cti = cti - 1
              cpi = cpi - 1
            }
            4 => {
              ins_ch.push((sp + cti, cpi))
              cti = cti - 1
            }
            5 => {
              del_ch.push((sp + cti, cpi))
              cpi = cpi - 1
            }
            _ => break
          }
        }
        outcomes.push({
          end: sp + t,
          cost: c,
          sub: subs.length(),
          ins: ins_ch.length(),
          del: del_ch.length(),
          subs,
          ins_ch,
          del_ch,
        })
      }
    }
    t = t - 1
  }
  outcomes.sort_by((a, b) => {
    if a.cost != b.cost {
      a.cost - b.cost
    } else {
      b.end - a.end
    }
  })
  outcomes
}
