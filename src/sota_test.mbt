// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "ReDoS immunity: pathological linear patterns finish in O(n*m)" {
  let buf = StringBuilder::StringBuilder()
  for _ in 0..<500 {
    buf.write_char('a')
  }
  buf.write_char('c')
  let evil = buf.to_string()
  let lin_cfg = { ..@moonregex.config, policy: @moonregex.LinearOnly, }
  for pat in ["(a+)+b", "(a|aa)+b", "(a*)*b", "(a|a?)+b"] {
    let p = @moonregex.compile(pat, config=lin_cfg)
    assert_true(p.is_linear())
    assert_true(p.full(evil) is None)
    assert_true(p.search(evil) is None)
  }
  // Under Backtrack policy, the same pattern hits the deterministic step limit.
  let bt_cfg = { ..@moonregex.config, policy: @moonregex.Backtrack, }
  let p_bt = @moonregex.compile("(a+)+b", config=bt_cfg)
  let hit_limit = try {
    let _ = p_bt.full("aaaaaaaaaaaaaaaaaaaaaaaaac", limit=200)
    false
  } catch {
    @moonregex.Refused::Exceeded(limit~, got~) => limit == 200 && got == 201
    _ => false
  }
  assert_true(hit_limit)
}

///|
test "LinearOnly statically rejects all backtracking constructs" {
  let lin_cfg = { ..@moonregex.config, policy: @moonregex.LinearOnly, }
  let nonlinear = [
    "(a)\\1", "a(?=b)", "(?<=a)b", "(?>a+)", "(a)?(?(1)b|c)", "(?R)", "(?:abc){e<=1}",
    "a(*PRUNE)b",
  ]
  for pat in nonlinear {
    let refused = try {
      let _ = @moonregex.compile(pat, config=lin_cfg)
      false
    } catch {
      e =>
        match e {
          @moonregex.Refused::UnsupportedLinear(..) =>
            e.error_class() == @parse.Refused
          _ => false
        }
    }
    assert_true(refused)
  }
}

///|
test "RegexConfig and Limits merge via @moonknob" {
  let base = @moonregex.config
  let merged_extra = @moonregex.resolve_config(
    config=base,
    policy=@moonregex.LinearOnly,
    step_limit=5000,
    dfa_cache_bytes=65536,
  )
  assert_eq(merged_extra.policy, @moonregex.LinearOnly)
  assert_eq(merged_extra.limits.step_limit, 5000)
  assert_eq(merged_extra.limits.dfa_cache_bytes, 65536)

  let merged_base = @moonregex.resolve_config(
    config=base,
    policy=@moonregex.LinearOnly,
    step_limit=5000,
    wins=@moonknob.Base,
  )
  assert_eq(merged_base.policy, @moonregex.Auto)
  assert_eq(merged_base.limits.step_limit, 10000000)

  let lim = @moonregex.resolve_limits(nest_limit=32)
  assert_eq(lim.nest_limit, 32)
  assert_eq(lim.step_limit, 10000000)
}

///|
test "lazy finditer short-circuits and splititer matches split" {
  // Build a 100,000-char haystack; taking 1 match via lazy finditer stops early.
  let buf = StringBuilder::StringBuilder()
  buf.write_string("id=42 ")
  for _ in 0..<25000 {
    buf.write_string("xxxx")
  }
  let big = buf.to_string()
  let first = @moonregex.compile("\\d+").finditer(big).take(1).collect()
  assert_eq(first.length(), 1)
  assert_eq(first[0].content(), "42")
  assert_eq(first[0].span(0), (3, 5))

  // splititer equals split with and without capturing groups and maxsplit
  let s = "a, b; c, d"
  let p1 = @moonregex.compile("\\s*[,;]\\s*")
  assert_eq(p1.splititer(s).collect(), p1.split(s))
  assert_eq(p1.splititer(s, maxsplit=2).collect(), p1.split(s, maxsplit=2))
  let p2 = @moonregex.compile("([,;])")
  assert_eq(p2.splititer(s).collect(), p2.split(s))
  assert_eq(@moonregex.splititer("\\s+", "one  two   three").collect(), [
    Some("one"),
    Some("two"),
    Some("three"),
  ])
}

///|
test "Match::expandf and chronological multi-turn captures" {
  let p = @moonregex.compile("(?<k>\\w+)=(?<v>\\d+)")
  let m = p.search("port=8080").unwrap()
  assert_eq(m.expandf("{k}:{v} ({0})"), "port:8080 (port=8080)")
  assert_eq(m.expandf("{{literal}} {1:>6}"), "{literal}   port")

  // Multi-turn repeated group records every capture chronologically
  let rep = @moonregex.compile("(?:(?<tok>\\w+)-)+")
  let rm = rep.search("one-two-three-").unwrap()
  assert_eq(rm.group(1), Some("three"))
  assert_eq(rm.captures(1), ["one", "two", "three"])
  assert_eq(rm.captures("tok"), ["one", "two", "three"])
  assert_eq(rm.spans(1), [(0, 3), (4, 7), (8, 13)])
  assert_eq(rm.starts(1), [0, 4, 8])
  assert_eq(rm.ends(1), [3, 7, 13])
  assert_eq(rm.allcaptures(), [["one-two-three-"], ["one", "two", "three"]])
  assert_eq(rm.capturesdict().get("tok"), Some(["one", "two", "three"]))
}

///|
test "ECMA-262 v unicodeSets and ES2025 duplicate group names" {
  let vflags = @moonregex.Flags::new(unicode_sets=true, unicode=false)
  let q = @moonregex.compile(
    "[\\q{abc|def|ab}]",
    flags=vflags,
    dialect=@moonregex.ecma262,
  )
  assert_true(q.is_linear())
  assert_eq(q.search("xxabcyy").unwrap().content(), "abc")
  assert_eq(q.search("xxdefyy").unwrap().content(), "def")
  assert_eq(q.search("xxabzyy").unwrap().content(), "ab")

  // Nested set subtraction and intersection
  let cons = @moonregex.compile(
    "[[a-z]--[aeiou]]+",
    flags=vflags,
    dialect=@moonregex.ecma262,
  )
  assert_eq(cons.findall("hello world"), [
    Some("h"),
    Some("ll"),
    Some("w"),
    Some("rld"),
  ])

  let adigit = @moonregex.compile(
    "[\\p{ASCII}&&\\p{Decimal_Number}]+",
    flags=vflags,
    dialect=@moonregex.ecma262,
  )
  assert_eq(adigit.findall("a123b٤٥٦c7"), [Some("123"), Some("7")])

  // RGI_Emoji minus Basic_Emoji matches multi-codepoint emoji sequences
  let seq_emoji = @moonregex.compile(
    "[\\p{RGI_Emoji}--\\p{Basic_Emoji}]",
    flags=vflags,
    dialect=@moonregex.ecma262,
  )
  // Keycap 1️⃣ (U+0031 U+FE0F U+20E3) is a multi-codepoint RGI sequence
  let keycap = "1\u{FE0F}\u{20E3}"
  assert_eq(seq_emoji.search("a" + keycap + "b").unwrap().content(), keycap)
  // Single-codepoint basic emoji 😀 (U+1F600) is subtracted out
  assert_true(seq_emoji.search("😀") is None)

  // Negated class containing multi-char string fails statically in ECMA-262 v
  let bad_neg = try {
    let _ = @moonregex.compile(
      "[^\\q{ab}]",
      flags=vflags,
      dialect=@moonregex.ecma262,
    )
    false
  } catch {
    @moonregex.Refused::Pattern(..) => true
    _ => false
  }
  assert_true(bad_neg)

  // ES2025 duplicate named capture groups across alternatives
  let dup = @moonregex.compile("(?<x>a)|(?<x>b)", dialect=@moonregex.ecma262)
  assert_eq(dup.search("a").unwrap().group("x"), Some("a"))
  assert_eq(dup.search("b").unwrap().group("x"), Some("b"))
}

///|
test "advanced fuzzy: nested subexpressions, weights, bestmatch, enhancematch" {
  // Nested alternation subexpression fuzzy
  let alt_fz = @moonregex.compile("(?:cat|dog){e<=1}")
  assert_eq(alt_fz.full("cot").unwrap().content(), "cot")
  assert_eq(alt_fz.full("dig").unwrap().content(), "dig")
  assert_eq(alt_fz.full("dg").unwrap().content(), "dg")
  assert_true(alt_fz.full("xyz") is None)

  // Nested quantifier subexpression fuzzy
  let rep_fz = @moonregex.compile("(?:ab+c){e<=1}")
  assert_eq(rep_fz.full("abbbc").unwrap().content(), "abbbc")
  assert_eq(rep_fz.full("abbbx").unwrap().content(), "abbbx")
  assert_true(rep_fz.full("axxx") is None)

  // Weighted cost expression `{2i+1d+1s<=2}`: 1 insertion costs 2 (ok), 2 ins costs 4 (fail)
  let wt = @moonregex.compile("(?:abc){2i+1d+1s<=2}")
  assert_true(wt.full("aXbc") is Some(_))
  assert_true(wt.full("aXYbc") is None)
  assert_true(wt.full("ab") is Some(_))
  assert_true(wt.full("a") is Some(_))

  // Colon weight syntax `{e<=2:2,1,1}`
  let wt2 = @moonregex.compile("(?:abc){e<=2:2,1,1}")
  assert_true(wt2.full("aXbc") is Some(_))
  assert_true(wt2.full("aXYbc") is None)

  // bestmatch prefers lower-cost exact match later in text
  let bm = @moonregex.compile(
    "(?:abc){e<=1}",
    flags=@moonregex.Flags::new(bestmatch=true),
  )
  let m = bm.search("axc ... abc").unwrap()
  assert_eq(m.content(), "abc")
  assert_eq(m.fuzzy_counts(), (0, 0, 0))

  // enhancematch chooses minimal-error alignment at the first matching start
  let em = @moonregex.compile(
    "(?:abc){e<=1}",
    flags=@moonregex.Flags::new(enhancematch=true),
  )
  let em_m = em.search("abc").unwrap()
  assert_eq(em_m.fuzzy_counts(), (0, 0, 0))
}

///|
test "posix leftmost-longest and reverse right-to-left" {
  let p_posix = @moonregex.compile(
    "a|ab",
    flags=@moonregex.Flags::new(posix=true),
  )
  assert_eq(p_posix.search("ab").unwrap().content(), "ab")
  let p_pcre = @moonregex.compile("a|ab")
  assert_eq(p_pcre.search("ab").unwrap().content(), "a")

  let p_rev = @moonregex.compile(
    "\\d+",
    flags=@moonregex.Flags::new(reverse=true),
  )
  let rm = p_rev.search("a1 b22 c333").unwrap()
  assert_eq(rm.content(), "333")
}

///|
test "Refused::error_class classifies Refused and Exceeded" {
  let c1 = try {
    let _ = @moonregex.compile("[unclosed")
    None
  } catch {
    e => Some(e.error_class())
  }
  assert_eq(c1, Some(@parse.Refused))

  let c2 = try {
    let _ = @moonregex.findall("(a)(b)", "ab")
    None
  } catch {
    e => Some(e.error_class())
  }
  assert_eq(c2, Some(@parse.Refused))

  let c3 = try {
    let _ = @moonregex.full("((a+)+)\\1b", "aaaaaaaaaaaaaaaaaaaa", limit=50)
    None
  } catch {
    e => Some(e.error_class())
  }
  assert_eq(c3, Some(@parse.Exceeded))
}
