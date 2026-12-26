// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn wf_distance(a : Array[Int32], b : Array[Int32]) -> Int32 {
  let m = a.length()
  let n = b.length()
  let prev = Array::makei(n + 1, j => j)
  let cur = Array::make(n + 1, 0)
  for i in 1..<=m {
    cur[0] = i
    for j in 1..<=n {
      let sub_cost = if a[i - 1] == b[j - 1] { 0 } else { 1 }
      let d1 = prev[j] + 1
      let d2 = cur[j - 1] + 1
      let d3 = prev[j - 1] + sub_cost
      let mut best = if d1 < d2 { d1 } else { d2 }
      if d3 < best {
        best = d3
      }
      cur[j] = best
    }
    for j in 0..<=n {
      prev[j] = cur[j]
    }
  }
  prev[n]
}

///|
test "Myers bit-parallel edit distance matches Wagner-Fischer DP" {
  let pairs = [
    ("kitten", "sitting"),
    ("abc", "abc"),
    ("abc", "ab"),
    ("abc", "abcd"),
    ("abc", "axc"),
    ("saturday", "sunday"),
    ("algorithm", "altruistic"),
    ("aaaa", "bbbb"),
    ("moonregex", "moonregx"),
    ("x", ""),
  ]
  for pair in pairs {
    let (p_str, t_str) = pair
    let p_codes = to_code_points(p_str)
    let t_codes = to_code_points(t_str)
    let got = myers_edit_distance(p_str[:], t_str[:])
    let want = wf_distance(p_codes, t_codes)
    assert_eq(got, want)
  }
}

///|
test "Teddy and Aho-Corasick prefilters match scalar scan" {
  // 4-literal alternation -> Teddy bit-parallel path
  let teddy_ast = @parse.parse("alpha|bravo|charlie|delta")
  let teddy_pf = Prefilter::extract(teddy_ast)
  assert_true(teddy_pf.is_active())
  assert_true(teddy_pf.kind is Teddy(..))
  let texts = [
    "nothing here at all", "prefix alpha suffix", "xxx bravo yyy charlie", "delta",
    "alph brv charl delt", "zz_charlie_end", "café delta 123",
  ]
  let prog = compile(teddy_ast)
  for s in texts {
    let r_auto = prog.search(s, mode=Auto)
    let r_bt = prog.search(s, mode=Backtrack)
    assert_eq(
      r_auto.map(r => (r.start, r.end)),
      r_bt.map(r => (r.start, r.end)),
    )
  }

  // 70 literals -> Aho-Corasick automaton path
  let ac_lits : Array[Array[Int32]] = []
  for i in 0..<70 {
    ac_lits.push(to_code_points("tok" + i.to_string() + "_"))
  }
  let ac_pf = Prefilter::from_literals(ac_lits)
  assert_true(ac_pf.is_active())
  assert_true(ac_pf.kind is AhoCorasick(..))
  let hay1 = to_code_points("leading tok67_ trailing")
  assert_eq(ac_pf.find_next(hay1, 0, hay1.length()), Some(8))
  let hay2 = to_code_points("nothing matches here")
  assert_eq(ac_pf.find_next(hay2, 0, hay2.length()), None)
  assert_eq(ac_pf.find_next_bytes(b"xx tok42_ yy"[:], 0, 12), Some(3))
}

///|
test "Differential: Lazy DFA == Tagged PikeVM == Backtrack VM" {
  let patterns = [
    "a+b", "(foo|foobar)baz", "[a-z]+_[0-9]{2,4}", "(a|ab)+c", "a*?b", "(\\w+)=(\\d+)",
    "^start.*end$", "\\bcat\\b", "(?:x|y|z){2,5}", "[^0-9]+",
  ]
  let inputs = [
    "", "aaab", "foobarbaz", "prefix foo_1234 suffix", "abababc", "xxb yybb", "key=42 other=99",
    "start middle end", "scatter cat catalog", "123xyz456",
  ]
  for pat in patterns {
    let ast = @parse.parse(pat)
    let prog = compile(ast)
    assert_true(prog.is_linear())
    for text in inputs {
      let r_auto = prog.search(text, mode=Auto)
      let r_bt = prog.search(text, mode=Backtrack)
      assert_eq(r_auto.map(r => r.spans), r_bt.map(r => r.spans))
      // Tiny DFA cache budget exercises cache flush and PikeVM fallback
      let r_tiny = prog.search(text, mode=Auto, dfa_cache_bytes=128)
      assert_eq(r_tiny.map(r => r.spans), r_bt.map(r => r.spans))
    }
  }
}

///|
test "Lazy DFA cache flush stays exact on state-heavy pattern" {
  let ast = @parse.parse("a[ab]{6}a")
  let prog = compile(ast)
  let text = "bbbbababaababbaaaabbbbbabaabbba"
  let r_big = prog.search(text, mode=Auto, dfa_cache_bytes=1048576)
  let r_small = prog.search(text, mode=Auto, dfa_cache_bytes=256)
  let r_bt = prog.search(text, mode=Backtrack)
  assert_eq(r_big.map(r => (r.start, r.end)), r_bt.map(r => (r.start, r.end)))
  assert_eq(r_small.map(r => (r.start, r.end)), r_bt.map(r => (r.start, r.end)))
}
