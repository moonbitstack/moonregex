// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// One match inside a raw `BytesView` without UTF-8 validation or transcoding.
struct BytesMatch {
  subject : BytesView
  result : @exec.MatchResult
}

///|
/// Byte offset where the whole match (or `group`) begins, or `-1` if unused.
pub fn BytesMatch::start(self : BytesMatch, group~ : Int32 = 0) -> Int32 {
  if group < 0 || group >= self.result.spans.length() {
    -1
  } else {
    self.result.spans[group].0
  }
}

///|
/// Byte offset just past where the whole match (or `group`) ends, or `-1`.
pub fn BytesMatch::end(self : BytesMatch, group~ : Int32 = 0) -> Int32 {
  if group < 0 || group >= self.result.spans.length() {
    -1
  } else {
    self.result.spans[group].1
  }
}

///|
/// `(start, end)` byte span for `group` (group 0 by default).
pub fn BytesMatch::span(
  self : BytesMatch,
  group~ : Int32 = 0,
) -> (Int32, Int32) {
  if group < 0 || group >= self.result.spans.length() {
    (-1, -1)
  } else {
    self.result.spans[group]
  }
}

///|
/// Slice of `subject` matched by `group`, or `None` when the group did not
/// participate.
pub fn BytesMatch::group(self : BytesMatch, group~ : Int32 = 0) -> BytesView? {
  let (s, e) = self.span(group~)
  if s < 0 || e < s || e > self.subject.length() {
    None
  } else {
    Some(self.subject[s:e])
  }
}

///|
/// Index shorthand `m[group]`, equivalent to `m.group(group~)`.
#alias("_[_]")
pub fn BytesMatch::item(self : BytesMatch, group : Int32) -> BytesView? {
  self.group(group~)
}

///|
/// The matched bytes (`group(0)`).
pub fn BytesMatch::content(self : BytesMatch) -> BytesView {
  self.subject[self.result.start:self.result.end]
}

///|
/// The bytes before the match.
pub fn BytesMatch::before(self : BytesMatch) -> BytesView {
  self.subject[0:self.result.start]
}

///|
/// The bytes after the match.
pub fn BytesMatch::after(self : BytesMatch) -> BytesView {
  self.subject[self.result.end:self.subject.length()]
}

///|
/// Number of capturing groups (excluding group 0).
pub fn BytesMatch::group_count(self : BytesMatch) -> Int32 {
  self.result.spans.length() - 1
}

///|
/// A compiled byte-oriented regular expression supporting `(?-u)` arbitrary
/// non-UTF-8 `[\x00-\xFF]` payloads, zero-transcoding `BytesView` matching,
/// generic `Haystack` execution, and incremental `StreamMatcher` streaming.
struct BytesPattern {
  pat : String
  flags : @parse.Flags
  ast : @parse.Ast
  program : @exec.Program
  config : @moonregex.RegexConfig
}

///|
fn policy_mode(policy : @moonregex.EnginePolicy) -> @exec.EngineMode {
  match policy {
    @moonregex.Auto => @exec.Auto
    @moonregex.LinearOnly => @exec.LinearOnly
    @moonregex.Backtrack => @exec.Backtrack
  }
}

///|
/// Compile a byte regular expression.
///
/// Defaults to ASCII/byte mode (`unicode=false`, `ascii=true`), accepting
/// `(?-u)` and raw `[\x00-\xFF]` byte ranges. Under `EnginePolicy::LinearOnly`,
/// patterns requiring backtracking fail statically with `UnsupportedLinear`.
#callsite(autofill(loc))
pub fn BytesPattern::compile(
  pattern : StringView,
  flags~ : @parse.Flags = @parse.Flags::new(ascii=true, unicode=false),
  config~ : @moonregex.RegexConfig = @moonregex.config,
  loc~ : SourceLoc,
) -> BytesPattern raise @parse.Refused {
  let ast = @parse.parse_bytes(
    pattern,
    flags~,
    nest_limit=config.limits.nest_limit,
  )
  let program = @exec.compile(
    ast,
    nfa_states_limit=config.limits.nfa_states_limit,
  )
  if config.policy is @moonregex.LinearOnly && !program.is_linear() {
    let reason = program
      .nonlinear_reason()
      .unwrap_or("nfa state budget exceeded")
    raise @parse.UnsupportedLinear(feature=reason, loc=loc.to_string())
  }
  { pat: pattern.to_owned(), flags: ast.flags(), ast, program, config, }
}

///|
/// The original pattern source string.
pub fn BytesPattern::pattern(self : BytesPattern) -> String {
  self.pat
}

///|
/// Effective flags after merging inline flags.
pub fn BytesPattern::flags(self : BytesPattern) -> @parse.Flags {
  self.flags
}

///|
/// Number of capturing groups, excluding group 0.
pub fn BytesPattern::groups(self : BytesPattern) -> Int32 {
  self.ast.groups()
}

///|
/// Whether this byte pattern executes strictly in linear $O(n \cdot m)$ time.
pub fn BytesPattern::is_linear(self : BytesPattern) -> Bool {
  self.program.is_linear()
}

///|
/// The active configuration (`EnginePolicy` and `Limits`).
pub fn BytesPattern::config(self : BytesPattern) -> @moonregex.RegexConfig {
  self.config
}

///|
fn bytes_to_codes(bytes : BytesView) -> Array[Int32] {
  Array::makei(bytes.length(), i => bytes[i].to_int())
}

///|
fn clamp_byte_region(
  len : Int32,
  pos : Int32,
  endpos : Int32,
) -> (Int32, Int32) {
  let s = if pos < 0 { 0 } else if pos > len { len } else { pos }
  let e = if endpos < 0 { len } else if endpos > len { len } else { endpos }
  (s, e)
}

///|
fn BytesPattern::eff_limit(self : BytesPattern, limit : Int32) -> Int32 {
  if limit == 10000000 {
    self.config.limits.step_limit
  } else {
    limit
  }
}

///|
/// Whether the pattern matches anywhere in `bytes`.
pub fn BytesPattern::is_match(
  self : BytesPattern,
  bytes : BytesView,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> Bool raise @parse.Refused {
  self.search(bytes, pos~, endpos~, limit~) is Some(_)
}

///|
/// Scan `bytes` for the leftmost match.
pub fn BytesPattern::search(
  self : BytesPattern,
  bytes : BytesView,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> BytesMatch? raise @parse.Refused {
  let codes = bytes_to_codes(bytes)
  let (start, end) = clamp_byte_region(codes.length(), pos, endpos)
  match
    self.program.search_codes(
      codes,
      pos=start,
      end~,
      limit=self.eff_limit(limit),
      mode=policy_mode(self.config.policy),
      dfa_cache_bytes=self.config.limits.dfa_cache_bytes,
      recursion_limit=self.config.limits.recursion_limit,
    ) {
    None => None
    Some(r) => Some({ subject: bytes, result: r, })
  }
}

///|
/// Match anchored at byte offset `pos`.
pub fn BytesPattern::prefix(
  self : BytesPattern,
  bytes : BytesView,
  pos~ : Int32 = 0,
  limit~ : Int32 = 10000000,
) -> BytesMatch? raise @parse.Refused {
  let codes = bytes_to_codes(bytes)
  let (start, _) = clamp_byte_region(codes.length(), pos, -1)
  match
    self.program.prefix_codes(
      codes,
      pos=start,
      limit=self.eff_limit(limit),
      mode=policy_mode(self.config.policy),
      dfa_cache_bytes=self.config.limits.dfa_cache_bytes,
      recursion_limit=self.config.limits.recursion_limit,
    ) {
    None => None
    Some(r) => Some({ subject: bytes, result: r, })
  }
}

///|
/// Match the entire byte slice `pos..endpos`.
pub fn BytesPattern::full(
  self : BytesPattern,
  bytes : BytesView,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> BytesMatch? raise @parse.Refused {
  let codes = bytes_to_codes(bytes)
  let (start, end) = clamp_byte_region(codes.length(), pos, endpos)
  match
    self.program.full_codes(
      codes,
      pos=start,
      end~,
      limit=self.eff_limit(limit),
      mode=policy_mode(self.config.policy),
      dfa_cache_bytes=self.config.limits.dfa_cache_bytes,
      recursion_limit=self.config.limits.recursion_limit,
    ) {
    None => None
    Some(r) => Some({ subject: bytes, result: r, })
  }
}

///|
/// Lazily iterate over every non-overlapping match in `bytes`.
pub fn BytesPattern::finditer(
  self : BytesPattern,
  bytes : BytesView,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
) -> Iter[BytesMatch] {
  let codes = bytes_to_codes(bytes)
  let (start, end) = clamp_byte_region(codes.length(), pos, endpos)
  let eff_lim = self.eff_limit(limit)
  let mode = policy_mode(self.config.policy)
  let cache = self.config.limits.dfa_cache_bytes
  let rlim = self.config.limits.recursion_limit
  let mut p = start
  let mut must_advance = false
  let mut done = false
  Iter(() => {
    if done {
      return None
    }
    while p <= end {
      let res = self.program.search_codes(
        codes,
        pos=p,
        end~,
        limit=eff_lim,
        must_advance~,
        mode~,
        dfa_cache_bytes=cache,
        recursion_limit=rlim,
      ) catch {
        _ => {
          done = true
          return None
        }
      }
      match res {
        None =>
          if must_advance {
            must_advance = false
            p = p + 1
          } else {
            done = true
            return None
          }
        Some(r) => {
          if r.end == r.start {
            p = r.end
            must_advance = true
          } else {
            p = r.end
            must_advance = false
          }
          return Some({ subject: bytes, result: r, })
        }
      }
    }
    done = true
    None
  })
}

///|
/// Search any custom `Haystack` implementation, returning the matched native
/// `(start_offset, end_offset)` span.
pub fn[H : Haystack] BytesPattern::search_haystack(
  self : BytesPattern,
  hay : H,
  limit~ : Int32 = 10000000,
) -> (Int32, Int32)? raise @parse.Refused {
  let (units, offsets) = decode_haystack(hay)
  match
    self.program.search_codes(
      units,
      pos=0,
      end=units.length(),
      limit=self.eff_limit(limit),
      mode=policy_mode(self.config.policy),
      dfa_cache_bytes=self.config.limits.dfa_cache_bytes,
      recursion_limit=self.config.limits.recursion_limit,
    ) {
    None => None
    Some(r) => Some((offsets[r.start], offsets[r.end]))
  }
}

///|
/// Create an incremental cross-chunk `StreamMatcher` for this pattern.
pub fn BytesPattern::stream(
  self : BytesPattern,
) -> StreamMatcher raise @parse.Refused {
  StreamMatcher::new(self)
}
