// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "nested quantifiers on 3000 chars do not overflow stack" {
  let text = "a".repeat(3000)
  for pat in ["(a+)+b", "a+b", "(a*)*b"] {
    let re = @moonregex.compile(pat)
    let matched = re.search(text) catch {
      @parse.Exceeded(..) => None
      _ => fail("unexpected error")
    }
    assert_true(matched is None)
  }
}

///|
test "long greedy and lazy repetition matches 3000 chars without overflow" {
  let text = "a".repeat(3000) + "b"
  let g = @moonregex.compile("(a+)+b").search(text)
  assert_true(g is Some(_))
  let l = @moonregex.compile("(a+?)+?b").search(text)
  assert_true(l is Some(_))
}
