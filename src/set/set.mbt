// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Which patterns in a `RegexSet` matched a given subject.
struct RegexSetMatches {
  flags : Array[Bool]
  matched_count : Int32
}

///|
/// Whether at least one pattern in the set matched.
pub fn RegexSetMatches::matched_any(self : RegexSetMatches) -> Bool {
  self.matched_count > 0
}

///|
/// Whether pattern `index` matched.
pub fn RegexSetMatches::matched(self : RegexSetMatches, index : Int32) -> Bool {
  if index < 0 || index >= self.flags.length() {
    false
  } else {
    self.flags[index]
  }
}

///|
/// Index shorthand `matches[i]`, returning whether pattern `i` matched.
#alias("_[_]")
pub fn RegexSetMatches::at(self : RegexSetMatches, index : Int32) -> Bool {
  self.matched(index)
}

///|
/// Total number of patterns in the set.
pub fn RegexSetMatches::length(self : RegexSetMatches) -> Int32 {
  self.flags.length()
}

///|
/// Number of patterns that matched.
pub fn RegexSetMatches::count(self : RegexSetMatches) -> Int32 {
  self.matched_count
}

///|
/// Lazily iterate over the indices of every pattern that matched, in ascending
/// order.
pub fn RegexSetMatches::iter(self : RegexSetMatches) -> Iter[Int32] {
  let n = self.flags.length()
  let mut i : Int32 = 0
  Iter(() => {
    while i < n {
      let cur = i
      i = i + 1
      if self.flags[cur] {
        return Some(cur)
      }
    }
    None
  })
}

///|
/// Collect the ascending indices of every matching pattern into an `Array`.
pub fn RegexSetMatches::to_array(self : RegexSetMatches) -> Array[Int32] {
  self.iter().collect()
}

///|
/// A compiled collection of regular expressions matched simultaneously in a
/// single pass over the input text or bytes.
struct RegexSet {
  raw : Array[String]
  linear_nfa : @exec.LinearNfa?
  linear_ids : Array[Int32]
  dfa_classes : @exec.CharClasses?
  fallbacks : Array[(Int32, @moonregex.Pattern)]
  dfa_cache_bytes : Int32
  all_linear : Bool
}

///|
/// Compile multiple patterns into a single-pass `RegexSet`.
///
/// Linear-eligible patterns share one union Thompson NFA (and Lazy Hybrid DFA
/// when anchor-free). Patterns that require backtracking fall back per pattern
/// under `Auto`/`Backtrack`, or fail statically under `EnginePolicy::LinearOnly`.
#callsite(autofill(loc))
pub fn RegexSet::compile(
  patterns : ArrayView[StringView],
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  config~ : @moonregex.RegexConfig = @moonregex.config,
  loc~ : SourceLoc,
) -> RegexSet raise @parse.Refused {
  let raw : Array[String] = []
  let linear_asts : Array[@parse.Ast] = []
  let linear_ids : Array[Int32] = []
  let fallbacks : Array[(Int32, @moonregex.Pattern)] = []
  let mut all_dfa = true
  for idx, pat in patterns {
    let s = pat.to_owned()
    raw.push(s)
    let ast = @parse.parse(
      pat,
      flags~,
      dialect~,
      nest_limit=config.limits.nest_limit,
    )
    match @exec.find_nonlinear(ast.root()) {
      None => {
        if !@exec.can_use_dfa(ast.root()) ||
          ast.flags().reverse ||
          ast.flags().posix {
          all_dfa = false
        }
        linear_asts.push(ast)
        linear_ids.push(idx)
      }
      Some(reason) => {
        if config.policy is @moonregex.LinearOnly {
          raise @parse.UnsupportedLinear(feature=reason, loc=loc.to_string())
        }
        let compiled = @moonregex.compile(s, flags~, dialect~, config~)
        fallbacks.push((idx, compiled))
      }
    }
  }
  let linear_nfa = if linear_asts.length() == 0 {
    None
  } else {
    let budget = if config.limits.nfa_states_limit * 4 > 400000 {
      config.limits.nfa_states_limit * 4
    } else {
      400000
    }
    @exec.compile_nfa_set(linear_asts, max_states=budget)
  }
  let (nfa_opt, extra_fb) = match linear_nfa {
    Some(nfa) => (Some(nfa), fallbacks)
    None =>
      if linear_asts.length() == 0 {
        (None, fallbacks)
      } else {
        if config.policy is @moonregex.LinearOnly {
          raise @parse.UnsupportedLinear(
            feature="nfa state budget exceeded",
            loc=loc.to_string(),
          )
        }
        for i in linear_ids {
          let compiled = @moonregex.compile(raw[i], flags~, dialect~, config~)
          fallbacks.push((i, compiled))
        }
        (None, fallbacks)
      }
  }
  let dfa_classes = match (all_dfa, nfa_opt) {
    (true, Some(nfa)) => Some(@exec.build_char_classes(nfa))
    _ => None
  }
  {
    raw,
    linear_nfa: nfa_opt,
    linear_ids,
    dfa_classes,
    fallbacks: extra_fb,
    dfa_cache_bytes: config.limits.dfa_cache_bytes,
    all_linear: extra_fb.length() == 0,
  }
}

///|
/// Whether the set contains zero patterns.
pub fn RegexSet::is_empty(self : RegexSet) -> Bool {
  self.raw.length() == 0
}

///|
/// Total number of patterns in the set.
pub fn RegexSet::length(self : RegexSet) -> Int32 {
  self.raw.length()
}

///|
/// The original pattern strings in compilation order.
pub fn RegexSet::patterns(self : RegexSet) -> Array[String] {
  self.raw.copy()
}

///|
/// Whether every pattern in the set runs on the single-pass linear automaton.
pub fn RegexSet::is_linear(self : RegexSet) -> Bool {
  self.all_linear
}

///|
fn RegexSet::run_codes(
  self : RegexSet,
  chars : Array[Int32],
  text_for_fb : String?,
  early_exit : Bool,
  anchored_start : Bool,
  anchored_end : Bool,
) -> RegexSetMatches raise @parse.Refused {
  let total = self.raw.length()
  let hits = Array::make(total, false)
  let mut count = 0
  match self.linear_nfa {
    Some(nfa) => {
      let linear_hits = match self.dfa_classes {
        Some(cls) =>
          match
            @exec.dfa_set_matches(
              nfa,
              cls,
              chars,
              max_cache_bytes=self.dfa_cache_bytes,
              early_exit~,
              anchored_start~,
              anchored_end~,
            ) {
            Some(m) => m
            None =>
              @exec.pike_set_matches(
                nfa,
                chars,
                early_exit~,
                anchored_start~,
                anchored_end~,
              )
          }
        None =>
          @exec.pike_set_matches(
            nfa,
            chars,
            early_exit~,
            anchored_start~,
            anchored_end~,
          )
      }
      for j, ok in linear_hits {
        if ok {
          let orig = self.linear_ids[j]
          if !hits[orig] {
            hits[orig] = true
            count = count + 1
            if early_exit {
              return { flags: hits, matched_count: count, }
            }
          }
        }
      }
    }
    None => ()
  }
  if self.fallbacks.length() > 0 {
    let text = match text_for_fb {
      Some(s) => s
      None => bytes_codes_to_string(chars)
    }
    for entry in self.fallbacks {
      let (idx, pat) = entry
      let ok = if anchored_start && anchored_end {
        pat.full(text) is Some(_)
      } else if anchored_start {
        pat.prefix(text) is Some(_)
      } else {
        pat.search(text) is Some(_)
      }
      if ok && !hits[idx] {
        hits[idx] = true
        count = count + 1
        if early_exit {
          return { flags: hits, matched_count: count, }
        }
      }
    }
  }
  { flags: hits, matched_count: count, }
}

///|
fn bytes_codes_to_string(codes : Array[Int32]) -> String {
  let buf = StringBuilder::StringBuilder()
  for c in codes {
    buf.write_char(c.unsafe_to_char())
  }
  buf.to_string()
}

///|
/// Whether any pattern in the set matches anywhere in `text`.
pub fn RegexSet::is_match(
  self : RegexSet,
  text : StringView,
) -> Bool raise @parse.Refused {
  let s = text.to_owned()
  let chars = @exec.to_code_points(s)
  self.run_codes(chars, Some(s), true, false, false).matched_any()
}

///|
/// Find every pattern in the set that matches anywhere in `text`, in one pass.
pub fn RegexSet::matches(
  self : RegexSet,
  text : StringView,
) -> RegexSetMatches raise @parse.Refused {
  let s = text.to_owned()
  let chars = @exec.to_code_points(s)
  self.run_codes(chars, Some(s), false, false, false)
}

///|
/// Whether any pattern in the set matches the entire `text` (anchored at both
/// ends).
pub fn RegexSet::is_full_match(
  self : RegexSet,
  text : StringView,
) -> Bool raise @parse.Refused {
  let s = text.to_owned()
  let chars = @exec.to_code_points(s)
  self.run_codes(chars, Some(s), true, true, true).matched_any()
}

///|
/// Find every pattern in the set that matches the entire `text` (anchored at
/// both ends), in one pass.
pub fn RegexSet::full_matches(
  self : RegexSet,
  text : StringView,
) -> RegexSetMatches raise @parse.Refused {
  let s = text.to_owned()
  let chars = @exec.to_code_points(s)
  self.run_codes(chars, Some(s), false, true, true)
}

///|
/// Find every pattern in the set that matches anywhere in raw `bytes`.
pub fn RegexSet::matches_bytes(
  self : RegexSet,
  bytes : BytesView,
) -> RegexSetMatches raise @parse.Refused {
  let n = bytes.length()
  let codes = Array::makei(n, i => bytes[i].to_int())
  self.run_codes(codes, None, false, false, false)
}
