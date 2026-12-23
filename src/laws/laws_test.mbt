// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "matcher depth and span laws" {
  assert_true(@laws.law_call_depth_bounded(0, 512))
  assert_true(@laws.law_call_depth_bounded(511, 512))
  assert_true(@laws.law_match_span_partition(3, 3))
  assert_true(@laws.law_match_span_partition(3, 9))
}
