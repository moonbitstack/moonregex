// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn run_static_dfa(dfa : @exec.StaticDfa, text : StringView) -> Bool {
  let mut state = dfa.start_state
  if dfa.accept[state] {
    return true
  }
  for ch in text {
    let cp = ch.to_int()
    let c = if cp >= 0 && cp < 128 {
      dfa.ascii_class[cp]
    } else {
      dfa.non_ascii_class
    }
    state = dfa.trans[state * dfa.num_classes + c]
    if state < 0 {
      return false
    }
    if dfa.accept[state] {
      return true
    }
  }
  false
}

///|
test "codegen validates #regex.compile and emits syntactically valid .g.mbt" {
  let src =
    #|///|
    #|#regex.compile(pattern="[a-z]+_[0-9]+", linear=true)
    #|fn token_rule() -> Unit { () }
    #|
    #|///|
    #|#regex.compile(pattern="(?:http|https)://[a-z0-9.-]+", name="url")
    #|fn url_rule() -> Unit { () }
  let specs = @codegen.check_source("rules.mbt", src)
  assert_eq(specs.length(), 2)
  assert_eq(specs[0].fn_prefix, "token_rule")
  assert_true(specs[0].static_dfa is Some(_))
  assert_eq(specs[1].fn_prefix, "url")
  assert_true(specs[1].static_dfa is Some(_))

  let emitted = @codegen.generate_source("rules.mbt", src)
  @gen.verify_generated_source(emitted, file="rules.g.mbt")
  assert_true(emitted.contains("pub fn token_rule_is_match"))
  assert_true(emitted.contains("pub fn url_is_match"))
  assert_true(emitted.contains("let token_rule_dfa_trans"))

  // Bit-for-bit parity between exported static DFA and runtime @moonregex.compile
  let dfa = specs[0].static_dfa.unwrap()
  let rt = @moonregex.compile(specs[0].pattern)
  let samples = [
    "abc_123", "prefix foo_99 suffix", "ABC_123", "abc_", "_123", "é_1", "",
  ]
  for s in samples {
    assert_eq(run_static_dfa(dfa, s[:]), rt.search(s) is Some(_))
  }
}

///|
test "codegen rejects invalid regex syntax and non-linear patterns with source location" {
  let bad_syntax =
    #|///|
    #|#regex.compile(pattern="[unclosed")
    #|fn bad() -> Unit { () }
  let got_syntax = try {
    let _ = @codegen.check_source("bad.mbt", bad_syntax)
    false
  } catch {
    @codegen.InvalidPattern(file~, pattern~, ..) =>
      file == "bad.mbt" && pattern == "[unclosed"
    _ => false
  }
  assert_true(got_syntax)

  let bad_linear =
    #|///|
    #|#regex.compile(pattern="([a-z]+)\\1", linear=true)
    #|fn dup() -> Unit { () }
  let got_linear = try {
    let _ = @codegen.check_source("dup.mbt", bad_linear)
    false
  } catch {
    @codegen.NonLinearPattern(file~, feature~, ..) =>
      file == "dup.mbt" && feature == "backreference"
    _ => false
  }
  assert_true(got_linear)
}
