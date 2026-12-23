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
