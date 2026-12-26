// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "RegexSet matches multiple patterns in one pass" {
  let s = @set.RegexSet::compile(["\\d+", "[a-z]+", "^foo", "bar$"])
  assert_false(s.is_empty())
  assert_eq(s.length(), 4)
  assert_true(s.is_linear())
  assert_true(s.is_match("foo123bar"))
  let m = s.matches("foo123bar")
  assert_true(m.matched_any())
  assert_eq(m.count(), 4)
  assert_true(m[0])
  assert_true(m[1])
  assert_true(m[2])
  assert_true(m[3])
  assert_eq(m.to_array(), [0, 1, 2, 3])
  let m2 = s.matches("xyz")
  assert_eq(m2.to_array(), [1])
  assert_false(m2[0])
  assert_true(m2[1])
  assert_false(s.is_match("---"))
}

///|
test "RegexSet handles empty set and mixed nonlinear fallback" {
  let empty = @set.RegexSet::compile([])
  assert_true(empty.is_empty())
  assert_false(empty.is_match("abc"))
  assert_eq(empty.matches("abc").to_array(), [])

  let mixed = @set.RegexSet::compile(["foo", "(\\w+)\\s+\\1", "\\d{3}"])
  assert_false(mixed.is_linear())
  let m = mixed.matches("foo hello hello 999")
  assert_eq(m.to_array(), [0, 1, 2])
  let m2 = mixed.matches("hello world")
  assert_eq(m2.to_array(), [])

  // Under LinearOnly, nonlinear patterns in a set fail statically.
  let lin_cfg = { ..@moonregex.config, policy: @moonregex.LinearOnly, }
  let refused = try {
    let _ = @set.RegexSet::compile(["foo", "(a)\\1"], config=lin_cfg)
    false
  } catch {
    @parse.UnsupportedLinear(..) => true
    _ => false
  }
  assert_true(refused)
}

///|
test "RegexSet 500-pattern equivalence against Pattern::search" {
  let pats : Array[String] = []
  for i in 0..<500 {
    if i % 5 == 0 {
      pats.push("tok" + i.to_string() + "_[0-9]+")
    } else if i % 5 == 1 {
      pats.push("alpha_" + i.to_string())
    } else if i % 5 == 2 {
      pats.push("beta_" + i.to_string() + "(?:x|y)")
    } else if i % 5 == 3 {
      pats.push("gamma" + i.to_string() + "z+")
    } else {
      pats.push("delta-" + i.to_string())
    }
  }
  let views = pats.map(p => p[:])
  let set = @set.RegexSet::compile(views)
  assert_eq(set.length(), 500)
  assert_true(set.is_linear())
  let hay = "prefix tok0_42 alpha_11 beta_22y gamma498zzz delta-499 suffix"
  let got = set.matches(hay).to_array()
  let want : Array[Int32] = []
  for i, p in pats {
    if @moonregex.search(p, hay) is Some(_) {
      want.push(i)
    }
  }
  assert_eq(got, want)
  assert_eq(got, [0, 1, 4, 11, 22, 49, 498, 499])
}

///|
test "RegexSet full_matches and matches_bytes" {
  let s = @set.RegexSet::compile(["a+", "ab+", "b+"])
  assert_eq(s.full_matches("abbb").to_array(), [1])
  assert_true(s.is_full_match("aaa"))
  assert_false(s.is_full_match("aabb"))
  let bm = s.matches_bytes(b"xxabbb")
  assert_eq(bm.to_array(), [0, 1, 2])
}
