// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A compiled pattern: the tree it came from, the flat program it became, and
/// the source, so it can answer what Python's `re` answers of a `Pattern` —
/// its string, its flags, how many groups, and what they are named.
pub(all) struct Pattern {
  priv pat : String
  priv flags : @parse.Flags
  priv dialect : @parse.Dialect
  priv ast : @parse.Ast
  priv program : @exec.Program
  priv partial : Bool
  priv config : RegexConfig
}

///|
/// The pattern's source text.
pub fn Pattern::pattern(self : Pattern) -> String {
  self.pat
}

///|
/// The effective flags.
pub fn Pattern::flags(self : Pattern) -> @parse.Flags {
  self.flags
}

///|
/// The dialect the pattern was read under.
pub fn Pattern::dialect(self : Pattern) -> @parse.Dialect {
  self.dialect
}

///|
/// How many capturing groups the pattern has, group 0 not counted — Python's
/// `Pattern.groups`.
pub fn Pattern::groups(self : Pattern) -> Int32 {
  self.ast.groups()
}

///|
/// Group name to slot, as Python's `Pattern.groupindex`.
pub fn Pattern::groupindex(self : Pattern) -> Map[String, Array[Int32]] {
  self.ast.groupindex()
}

///|
/// The `\L<name>` lists the pattern used, name to items — `regex.Pattern.named_lists`.
pub fn Pattern::named_lists(self : Pattern) -> Map[String, Array[String]] {
  self.ast.named_lists()
}

///|
/// The syntax tree re-printed, as Python's `Pattern.dump` would.
pub fn Pattern::dump(self : Pattern) -> String {
  self.ast.dump()
}

///|
/// Whether the pattern was compiled for partial matching.
pub fn Pattern::partial(self : Pattern) -> Bool {
  self.partial
}

///|
/// The active configuration (`EnginePolicy` and `Limits`) for this pattern.
pub fn Pattern::config(self : Pattern) -> RegexConfig {
  self.config
}

///|
/// Whether this pattern executes strictly in linear $O(n \cdot m)$ time without
/// backtracking.
pub fn Pattern::is_linear(self : Pattern) -> Bool {
  self.program.is_linear()
}

///|
fn region(text : String, pos : Int32, endpos : Int32) -> (Int32, Int32) {
  let n = cp_length(text)
  let start = if pos < 0 { 0 } else if pos > n { n } else { pos }
  let end = if endpos < 0 { n } else if endpos > n { n } else { endpos }
  (start, end)
}

///|
fn Pattern::eff_limit(self : Pattern, limit : Int32) -> Int32 {
  if limit == 10000000 {
    self.config.limits.step_limit
  } else {
    limit
  }
}

///|
/// Scan `text` for the leftmost match.
pub fn Pattern::search(
  self : Pattern,
  text : String,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> Match? raise @parse.Refused {
  self.search_from(text, pos, endpos, false, limit)
}

///|
fn Pattern::search_from(
  self : Pattern,
  text : String,
  pos : Int32,
  endpos : Int32,
  must_advance : Bool,
  limit : Int32,
) -> Match? raise @parse.Refused {
  let (start, end) = region(text, pos, endpos)
  match
    self.program.search(
      text,
      pos=start,
      endpos=end,
      limit=self.eff_limit(limit),
      must_advance~,
      partial=self.partial,
      mode=self.config.policy.to_mode(),
      dfa_cache_bytes=self.config.limits.dfa_cache_bytes,
      recursion_limit=self.config.limits.recursion_limit,
    ) {
    None => None
    Some(r) =>
      Some(Match::{ pattern: self, text, result: r, pos: start, endpos: end, })
  }
}

///|
/// Match only at `pos`.
pub fn Pattern::prefix(
  self : Pattern,
  text : String,
  pos~ : Int32 = 0,
  limit~ : Int32 = 10000000,
) -> Match? raise @parse.Refused {
  let (start, end) = region(text, pos, -1)
  match
    self.program.prefix(
      text,
      pos=start,
      limit=self.eff_limit(limit),
      partial=self.partial,
      mode=self.config.policy.to_mode(),
      dfa_cache_bytes=self.config.limits.dfa_cache_bytes,
      recursion_limit=self.config.limits.recursion_limit,
    ) {
    None => None
    Some(r) =>
      Some(Match::{ pattern: self, text, result: r, pos: start, endpos: end, })
  }
}

///|
/// Match the whole region `pos..endpos`.
pub fn Pattern::full(
  self : Pattern,
  text : String,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> Match? raise @parse.Refused {
  let (start, end) = region(text, pos, endpos)
  match
    self.program.full(
      text,
      pos=start,
      endpos=end,
      limit=self.eff_limit(limit),
      partial=self.partial,
      mode=self.config.policy.to_mode(),
      dfa_cache_bytes=self.config.limits.dfa_cache_bytes,
      recursion_limit=self.config.limits.recursion_limit,
    ) {
    None => None
    Some(r) =>
      Some(Match::{ pattern: self, text, result: r, pos: start, endpos: end, })
  }
}

///|
/// Replace matches with `repl`, as `sub` at the module level.
pub fn Pattern::sub(
  self : Pattern,
  text : String,
  repl : String,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> String raise @parse.Refused {
  self.subn(text, repl, count~, pos~, endpos~, limit~).0
}

///|
/// Replace matches with `repl`, returning the new text and the count, as `subn`
/// at the module level.
pub fn Pattern::subn(
  self : Pattern,
  text : String,
  repl : String,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> (String, Int32) raise @parse.Refused {
  self.replace(text, m => expand(repl, m), count~, pos~, endpos~, limit~)
}

///|
/// Replace matches with `f(match)`, as `subn_with` at the module level.
pub fn Pattern::subn_with(
  self : Pattern,
  text : String,
  f : (Match) -> String raise @parse.Refused,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> (String, Int32) raise @parse.Refused {
  self.replace(text, f, count~, pos~, endpos~, limit~)
}

///|
/// Replace matches with `f(match)`, as `sub_with` at the module level.
pub fn Pattern::sub_with(
  self : Pattern,
  text : String,
  f : (Match) -> String raise @parse.Refused,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> String raise @parse.Refused {
  self.replace(text, f, count~, pos~, endpos~, limit~).0
}

///|
/// Replace matches with `repl`, as `regex.subf` — `repl` is a format template
/// whose fields name groups (`{}`, `{0}`, `{name}`, `{0[0]}`), with an optional
/// `:spec`.
pub fn Pattern::subf(
  self : Pattern,
  text : String,
  repl : String,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> String raise @parse.Refused {
  self.replace(text, m => expandf(repl, m), count~, pos~, endpos~, limit~).0
}

///|
/// Replace matches with `repl`, returning the new text and the count, as
/// `regex.subfn`.
pub fn Pattern::subfn(
  self : Pattern,
  text : String,
  repl : String,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> (String, Int32) raise @parse.Refused {
  self.replace(text, m => expandf(repl, m), count~, pos~, endpos~, limit~)
}

///|
fn Pattern::replace(
  self : Pattern,
  text : String,
  f : (Match) -> String raise @parse.Refused,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> (String, Int32) raise @parse.Refused {
  let (start, end) = region(text, pos, endpos)
  let buf = StringBuilder::StringBuilder()
  let mut last = start
  let mut n = 0
  for m in self.walk(text, pos~, endpos~, overlapped=false, limit~) {
    if count != 0 && n >= count {
      break
    }
    buf.write_string(slice_cp(text, last, m.start(0)))
    buf.write_string(f(m))
    last = m.end(0)
    n += 1
  }
  buf.write_string(slice_cp(text, last, end))
  (buf.to_string(), n)
}
