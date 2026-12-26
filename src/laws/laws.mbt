// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Incrementing call depth strictly below its ceiling keeps it within `[1, lim]`.
pub fn law_call_depth_bounded(
  depth : Int32,
  lim : Int32,
) -> Bool where {
  proof_require: depth >= 0 && lim >= 1 && lim < 1000000 && depth < lim,
  proof_ensure: res => res == true,
} {
  let next = depth + 1
  next >= 1 && next <= lim
}

///|
/// Valid match span endpoints partition cleanly into empty or non-empty.
pub fn law_match_span_partition(
  start : Int32,
  stop : Int32,
) -> Bool where {
  proof_require: start >= 0 && stop >= start,
  proof_ensure: res => res == true,
} {
  stop == start || stop > start
}

///|
/// Lazy Hybrid DFA flat transition slot `state * stride + cls` always stays
/// strictly inside `[0, max_states * stride)`.
pub fn law_dfa_cache_slot_bounded(
  state : Int32,
  cls : Int32,
  max_states : Int32,
  stride : Int32,
) -> Bool where {
  proof_require: state >= 0 &&
  cls >= 0 &&
  max_states >= 1 &&
  max_states <= 4096 &&
  stride >= 1 &&
  stride <= 256 &&
  state < max_states &&
  cls < stride,
  proof_ensure: res => res == true,
} {
  let slot = state * stride + cls
  let cap = max_states * stride
  slot >= 0 && slot < cap
}

///|
/// Visiting a fresh Thompson NFA state strictly decreases the remaining
/// unvisited measure, guaranteeing epsilon-closure termination in at most
/// `states` steps.
pub fn law_epsilon_closure_terminates(
  visited : Int32,
  states : Int32,
) -> Bool where {
  proof_require: states >= 1 &&
  states <= 100000 &&
  visited >= 0 &&
  visited < states,
  proof_ensure: res => res == true,
} {
  let rem_before = states - visited
  let rem_after = states - (visited + 1)
  rem_after >= 0 && rem_after < rem_before
}

///|
/// Complement distributes over union and intersection by De Morgan's laws,
/// guaranteeing `CharSet::negate` / `union` / `intersect` algebraic duality.
pub fn law_charset_demorgan(
  in_a : Bool,
  in_b : Bool,
) -> Bool where {
  proof_require: true,
  proof_ensure: res => res == true,
} {
  let u_lhs = !(in_a || in_b)
  let u_rhs = !in_a && !in_b
  let union_law = (u_lhs && u_rhs) || (!u_lhs && !u_rhs)
  let i_lhs = !(in_a && in_b)
  let i_rhs = !in_a || !in_b
  let inter_law = (i_lhs && i_rhs) || (!i_lhs && !i_rhs)
  union_law && inter_law
}
