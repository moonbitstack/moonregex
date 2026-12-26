// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Arbitrary nested sub-expression weighted Levenshtein edit-distance product
/// automaton over `(nfa_state, text_pos)` using a cost-layered Dial queue.
fn fuzzy_subexpr_candidates(
  nfa : LinearNfa,
  chars : Array[Int32],
  sp : Int32,
  len : Int32,
  ins_cap : Int32,
  del_cap : Int32,
  sub_cap : Int32,
  err_cap : Int32,
  w_ins : Int32,
  w_del : Int32,
  w_sub : Int32,
  max_cost : Int32,
) -> Array[FuzzyOutcome] {
  let num_states = nfa.states.length()
  if num_states == 0 || nfa.start < 0 {
    return []
  }
  let budget = if max_cost >= 0 {
    max_cost
  } else if err_cap >= 0 {
    err_cap * imax3(w_ins, w_del, w_sub)
  } else {
    ins_cap * w_ins + del_cap * w_del + sub_cap * w_sub
  }
  if budget < 0 || budget > 128 {
    return []
  }
  let buckets : Array[Array[(Int32, Int32, Int32, Int32, Int32)]] = Array::makei(
    budget + 1,
    _ => [],
  )
  let visited : Map[Int32, Int32] = Map([])
  let best_by_end : Map[Int32, FuzzyOutcome] = Map([])
  buckets[0].push((nfa.start, sp, 0, 0, 0))
  for cost = 0; cost <= budget; cost = cost + 1 {
    let q = buckets[cost]
    let mut head = 0
    while head < q.length() {
      let (st, pos, ins, del, sub) = q[head]
      head = head + 1
      let key = (pos - sp) * num_states + st
      match visited.get(key) {
        Some(prev_c) if prev_c <= cost => continue
        _ => visited.set(key, cost)
      }
      let cur_err = ins + del + sub
      let can_e = err_cap < 0 || cur_err + 1 <= err_cap
      match nfa.states[st] {
        Match(_) => {
          let cand : FuzzyOutcome = {
            end: pos,
            cost,
            sub,
            ins,
            del,
            subs: Array::makei(sub, k => (pos, k)),
            ins_ch: Array::makei(ins, k => (pos, k)),
            del_ch: Array::makei(del, k => (pos, k)),
          }
          match best_by_end.get(pos) {
            Some(prev) if prev.cost <= cost => ()
            _ => best_by_end.set(pos, cand)
          }
        }
        Split(x~, y~) | LoopSplit(x~, y~) => {
          buckets[cost].push((x, pos, ins, del, sub))
          buckets[cost].push((y, pos, ins, del, sub))
        }
        Save(next=nx, ..) | Keep(next=nx) =>
          buckets[cost].push((nx, pos, ins, del, sub))
        Anchor(kind~, next=nx) =>
          if eval_anchor(chars, len, sp, kind, pos) {
            buckets[cost].push((nx, pos, ins, del, sub))
          }
        Char(code~, next=nx) =>
          step_fuzzy_atom(
            buckets,
            st,
            nx,
            pos,
            len,
            pos < len && chars[pos] == code,
            cost,
            budget,
            ins,
            del,
            sub,
            ins_cap,
            del_cap,
            sub_cap,
            can_e,
            w_ins,
            w_del,
            w_sub,
          )
        Class(set~, next=nx) =>
          step_fuzzy_atom(
            buckets,
            st,
            nx,
            pos,
            len,
            pos < len && set.contains(chars[pos]),
            cost,
            budget,
            ins,
            del,
            sub,
            ins_cap,
            del_cap,
            sub_cap,
            can_e,
            w_ins,
            w_del,
            w_sub,
          )
        Any(except_newline~, next=nx) =>
          step_fuzzy_atom(
            buckets,
            st,
            nx,
            pos,
            len,
            pos < len && (!except_newline || chars[pos] != '\n'.to_int()),
            cost,
            budget,
            ins,
            del,
            sub,
            ins_cap,
            del_cap,
            sub_cap,
            can_e,
            w_ins,
            w_del,
            w_sub,
          )
        _ => ()
      }
    }
  }
  let out : Array[FuzzyOutcome] = []
  for _, v in best_by_end {
    out.push(v)
  }
  out.sort_by((a, b) => {
    if a.cost != b.cost {
      a.cost - b.cost
    } else {
      b.end - a.end
    }
  })
  out
}

///|
fn step_fuzzy_atom(
  buckets : Array[Array[(Int32, Int32, Int32, Int32, Int32)]],
  st : Int32,
  nx : Int32,
  pos : Int32,
  len : Int32,
  matched : Bool,
  cost : Int32,
  budget : Int32,
  ins : Int32,
  del : Int32,
  sub : Int32,
  ins_cap : Int32,
  del_cap : Int32,
  sub_cap : Int32,
  can_e : Bool,
  w_ins : Int32,
  w_del : Int32,
  w_sub : Int32,
) -> Unit {
  if matched {
    buckets[cost].push((nx, pos + 1, ins, del, sub))
  } else if pos < len && sub < sub_cap && can_e && cost + w_sub <= budget {
    buckets[cost + w_sub].push((nx, pos + 1, ins, del, sub + 1))
  }
  if del < del_cap && can_e && cost + w_del <= budget {
    buckets[cost + w_del].push((nx, pos, ins, del + 1, sub))
  }
  if pos < len && ins < ins_cap && can_e && cost + w_ins <= budget {
    buckets[cost + w_ins].push((st, pos + 1, ins + 1, del, sub))
  }
}
