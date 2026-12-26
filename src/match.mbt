// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// One match: where it sits in the text, and every group's span.
///
/// A span is a code-point range, so `start` and `end` read the way Python's do
/// — characters, not UTF-16 units — and `group` slices the original text back
/// out by those offsets.
pub(all) struct Match {
  priv pattern : Pattern
  priv text : String
  priv result : @exec.MatchResult
  /// The `pos` the search started at (Python's `Match.pos`).
  priv pos : Int32
  /// The `endpos` the search was bounded by (`-1` means lazily full length).
  priv endpos : Int32
}

///|
/// The `Pattern` that produced this match.
pub fn Match::pattern(self : Match) -> Pattern {
  self.pattern
}

///|
/// The subject text.
pub fn Match::string(self : Match) -> String {
  self.text
}

///|
/// The `pos` the search started at — Python's `Match.pos`.
pub fn Match::pos(self : Match) -> Int32 {
  self.pos
}

///|
/// The `endpos` the search was bounded by — Python's `Match.endpos`.
pub fn Match::endpos(self : Match) -> Int32 {
  if self.endpos < 0 {
    cp_length(self.text)
  } else {
    self.endpos
  }
}

///|
/// The `Pattern` that produced this match — Python's `Match.re`.
pub fn Match::re(self : Match) -> Pattern {
  self.pattern
}

///|
/// Whether this match is partial — `regex.Match.partial`: the pattern ran out
/// of text and would have gone on had the subject continued. Only a pattern
/// compiled with `partial=true` can answer one.
pub fn Match::partial(self : Match) -> Bool {
  self.result.partial
}

///|
/// Expand the Python replacement language in `template` against this match —
/// Python's `Match.expand`.
pub fn Match::expand(
  self : Match,
  template : String,
) -> String raise @parse.Refused {
  expand(template, self)
}

///|
/// Expand a `str.format`-style template (`{}`, `{1}`, `{name}`, `{1[0]}`,
/// `{1:>5}`) against this match — `regex.Match.expandf`.
pub fn Match::expandf(
  self : Match,
  template : String,
) -> String raise @parse.Refused {
  expandf(template, self)
}

///|
/// The edit counts of a fuzzy match, as `(substitutions, insertions,
/// deletions)`; all zero when the pattern was not fuzzy — Python's
/// `Match.fuzzy_counts`.
pub fn Match::fuzzy_counts(self : Match) -> (Int32, Int32, Int32) {
  match self.result.fuzzy {
    Some((s, i, d)) => (s, i, d)
    None => (0, 0, 0)
  }
}

///|
/// The individual edits of a fuzzy match, as `(substitutions, insertions,
/// deletions)` each a list of `(string_offset, pattern_offset)`; three empty
/// lists when the pattern was not fuzzy — Python's `Match.fuzzy_changes`.
pub fn Match::fuzzy_changes(
  self : Match,
) -> (Array[(Int32, Int32)], Array[(Int32, Int32)], Array[(Int32, Int32)]) {
  match self.result.fuzzy_changes {
    Some(x) => x
    None => ([], [], [])
  }
}

///|
/// The names of the marks `(*MARK:name)` set during the match, in the order
/// they were set — an empty list when none were.
pub fn Match::marks(self : Match) -> Array[String] {
  self.result.marks
}

///|
/// The text before the match — core's `MatchResult::before`.
pub fn Match::before(self : Match) -> StringView {
  let (start, _) = self.result.spans[0]
  let u_start = cp_to_utf16(self.text, start)
  self.text[:].exact_view(start=0, end=u_start)
}

///|
/// The text after the match — core's `MatchResult::after`.
pub fn Match::after(self : Match) -> StringView {
  let (_, end) = self.result.spans[0]
  let u_end = cp_to_utf16(self.text, end)
  self.text[:].exact_view(start=u_end, end=self.text.length())
}

///|
/// The matched text — core's `MatchResult::content`, and Python's `group(0)`.
pub fn Match::content(self : Match) -> StringView {
  let (start, end) = self.result.spans[0]
  let u_start = cp_to_utf16(self.text, start)
  let u_end = cp_to_utf16_from(self.text, u_start, start, end)
  self.text[:].exact_view(start=u_start, end=u_end)
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

///|
fn cp_length(text : String) -> Int32 {
  let mut n = 0
  for c in text {
    ignore(c)
    n += 1
  }
  n
}

///|
fn utf16_advance_one(text : String, u : Int32, u_end : Int32) -> Int32 {
  if u >= u_end {
    return u_end
  }
  let c1 = text.at(u).to_int()
  if c1 >= 0xD800 && c1 <= 0xDBFF && u + 1 < u_end {
    let c2 = text.at(u + 1).to_int()
    if c2 >= 0xDC00 && c2 <= 0xDFFF {
      return u + 2
    }
  }
  u + 1
}

///|
fn cp_to_utf16(text : String, target_cp : Int32) -> Int32 {
  cp_to_utf16_from(text, 0, 0, target_cp)
}

///|
fn cp_to_utf16_from(
  text : String,
  u0 : Int32,
  cp0 : Int32,
  target_cp : Int32,
) -> Int32 {
  let u_end = text.length()
  let mut u = u0
  let mut cp = cp0
  while cp < target_cp && u < u_end {
    u = utf16_advance_one(text, u, u_end)
    cp += 1
  }
  u
}

///|
fn slice_cp(text : String, start : Int32, end : Int32) -> String {
  if start >= end {
    return ""
  }
  let u_start = cp_to_utf16(text, start)
  let u_end = cp_to_utf16_from(text, u_start, start, end)
  text[:].exact_view(start=u_start, end=u_end).to_owned()
}

///|
fn expand(repl : String, m : Match) -> String raise @parse.Refused {
  let chars : Array[Char] = []
  for c in repl {
    chars.push(c)
  }
  let n = chars.length()
  let buf = StringBuilder::StringBuilder()
  let mut i = 0
  while i < n {
    let c = chars[i]
    if c == '\\' && i + 1 < n {
      let d = chars[i + 1]
      if d == 'g' && i + 2 < n && chars[i + 2] == '<' {
        let mut j = i + 3
        let mut name = ""
        while j < n && chars[j] != '>' {
          name = name + chars[j].to_string()
          j += 1
        }
        match m.group(parse_group_key(name)) {
          None => ()
          Some(s) => buf.write_string(s)
        }
        i = if j < n { j + 1 } else { n }
      } else if d >= '0' && d <= '9' {
        let mut j = i + 1
        let mut num = ""
        while j < n && chars[j] >= '0' && chars[j] <= '9' && num.length() < 2 {
          num = num + chars[j].to_string()
          j += 1
        }
        match m.group(Num(n=decimal_of(num))) {
          None => ()
          Some(s) => buf.write_string(s)
        }
        i = j
      } else {
        buf.write_string(escape_char(d))
        i += 2
      }
    } else {
      buf.write_char(c)
      i += 1
    }
  }
  buf.to_string()
}

///|
fn parse_group_key(name : String) -> Group {
  let mut all_digits = name.length() > 0
  for c in name {
    if !(c >= '0' && c <= '9') {
      all_digits = false
    }
  }
  if all_digits {
    Num(n=decimal_of(name))
  } else {
    Name(n=name)
  }
}

///|
fn decimal_of(s : String) -> Int32 {
  let mut v : Int32 = 0
  for c in s {
    v = v * 10 + (c.to_int() - '0'.to_int())
  }
  v
}

///|
fn escape_char(d : Char) -> String {
  if d == 'n' {
    "\n"
  } else if d == 't' {
    "\t"
  } else if d == 'r' {
    "\r"
  } else if d == 'f' {
    "\f"
  } else if d == 'v' {
    '\u{0b}'.to_string()
  } else if d == '\\' {
    "\\"
  } else {
    d.to_string()
  }
}
