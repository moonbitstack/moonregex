// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "matcher depth, span, DFA slot, closure, and De Morgan laws" {
  assert_true(@laws.law_call_depth_bounded(0, 512))
  assert_true(@laws.law_call_depth_bounded(511, 512))
  assert_true(@laws.law_match_span_partition(3, 3))
  assert_true(@laws.law_match_span_partition(3, 9))
  assert_true(@laws.law_dfa_cache_slot_bounded(0, 0, 128, 64))
  assert_true(@laws.law_dfa_cache_slot_bounded(127, 63, 128, 64))
  assert_true(@laws.law_epsilon_closure_terminates(0, 100))
  assert_true(@laws.law_epsilon_closure_terminates(99, 100))
  assert_true(@laws.law_charset_demorgan(false, false))
  assert_true(@laws.law_charset_demorgan(false, true))
  assert_true(@laws.law_charset_demorgan(true, false))
  assert_true(@laws.law_charset_demorgan(true, true))
}
