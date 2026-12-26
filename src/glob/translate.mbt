// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A regex metacharacter must be escaped when carried over literally.
fn is_regex_special(code : Int32) -> Bool {
  code == '.'.to_int() ||
  code == '^'.to_int() ||
  code == '$'.to_int() ||
  code == '*'.to_int() ||
  code == '+'.to_int() ||
  code == '?'.to_int() ||
  code == '('.to_int() ||
  code == ')'.to_int() ||
  code == '['.to_int() ||
  code == ']'.to_int() ||
  code == '{'.to_int() ||
  code == '}'.to_int() ||
  code == '|'.to_int() ||
  code == '\\'.to_int()
}

///|
/// Write one literal character, escaping it if the regex would read it as syntax.
fn write_literal(buf : StringBuilder, c : UInt16) -> Unit {
  if is_regex_special(c.to_int()) {
    buf.write_char('\\')
  }
  buf.write_char(c.unsafe_to_char())
}

///|
/// Translate a pattern to a regex fragment. `pathname` decides whether `*` and
/// `?` may cross a separator: `fnmatch` lets them, `Glob` does not.
fn translate_impl(pat : StringView, pathname : Bool) -> String {
  let buf = StringBuilder::StringBuilder()
  let n = pat.length()
  let mut i = 0
  while i < n {
    let code = pat.at(i).to_int()
    if code == '*'.to_int() {
      if pathname && i + 1 < n && pat.at(i + 1).to_int() == '*'.to_int() {
        // `**`: coupled to a following slash, it spans whole directories.
        if i + 2 < n && pat.at(i + 2).to_int() == '/'.to_int() {
          buf.write_string("(?:[^/]*/)*")
          i = i + 3
        } else {
          buf.write_string(".*")
          i = i + 2
        }
      } else {
        buf.write_string(if pathname { "[^/]*" } else { ".*" })
        i = i + 1
      }
      continue
    }
    if code == '?'.to_int() {
      buf.write_string(if pathname { "[^/]" } else { "." })
      i = i + 1
      continue
    }
    if code == '['.to_int() {
      let (frag, consumed) = translate_class(pat, i)
      buf.write_string(frag)
      i = i + consumed
      continue
    }
    if code == '{'.to_int() {
      let (frag, consumed) = translate_brace(pat, i, pathname)
      buf.write_string(frag)
      i = i + consumed
      continue
    }
    if code == '\\'.to_int() {
      if i + 1 < n {
        buf.write_char('\\')
        buf.write_char(pat.at(i + 1).unsafe_to_char())
        i = i + 2
      } else {
        buf.write_char('\\')
        i = i + 1
      }
      continue
    }
    write_literal(buf, pat.at(i))
    i = i + 1
  }
  buf.to_string()
}

///|
/// Translate a `[...]` character class. With no closing `]` the `[` is taken
/// literally, so a malformed class never breaks compilation.
fn translate_class(pat : StringView, i : Int32) -> (String, Int32) {
  let n = pat.length()
  let mut j = i + 1
  let mut closed = false
  while j < n {
    let code = pat.at(j).to_int()
    if code == '\\'.to_int() {
      j = j + 2
      continue
    }
    if code == ']'.to_int() {
      closed = true
      break
    }
    j = j + 1
  }
  if !closed {
    let buf = StringBuilder::StringBuilder()
    buf.write_char('\\')
    buf.write_char('[')
    let mut t = i + 1
    while t < n {
      let code = pat.at(t).to_int()
      if code == '\\'.to_int() {
        if t + 1 < n {
          buf.write_char('\\')
          buf.write_char(pat.at(t + 1).unsafe_to_char())
          t = t + 2
          continue
        } else {
          buf.write_char('\\')
          t = t + 1
          continue
        }
      }
      buf.write_char(pat.at(t).unsafe_to_char())
      t = t + 1
    }
    (buf.to_string(), n - i)
  } else {
    let buf = StringBuilder::StringBuilder()
    buf.write_char('[')
    let mut k = i + 1
    if k < j &&
      (pat.at(k).to_int() == '!'.to_int() || pat.at(k).to_int() == '^'.to_int()) {
      buf.write_char('^')
      k = k + 1
    }
    while k < j {
      let code = pat.at(k).to_int()
      if code == '\\'.to_int() {
        if k + 1 < j {
          buf.write_char('\\')
          buf.write_char(pat.at(k + 1).unsafe_to_char())
          k = k + 2
          continue
        } else {
          buf.write_char('\\')
          k = k + 1
          continue
        }
      }
      // A `lo-hi` range, unless `-` is the last char before `]`.
      if k + 2 < j &&
        pat.at(k + 1).to_int() == '-'.to_int() &&
        pat.at(k + 2).to_int() != ']'.to_int() {
        buf.write_char(pat.at(k).unsafe_to_char())
        buf.write_char('-')
        buf.write_char(pat.at(k + 2).unsafe_to_char())
        k = k + 3
        continue
      }
      if code == '^'.to_int() {
        buf.write_char('\\')
        buf.write_char('^')
      } else if is_regex_special(code) {
        buf.write_char('\\')
        buf.write_char(pat.at(k).unsafe_to_char())
      } else {
        buf.write_char(pat.at(k).unsafe_to_char())
      }
      k = k + 1
    }
    buf.write_char(']')
    (buf.to_string(), j + 1 - i)
  }
}

///|
/// Translate a `{a,b,c}` alternation, honouring nested braces and classes.
fn translate_brace(
  pat : StringView,
  i : Int32,
  pathname : Bool,
) -> (String, Int32) {
  let n = pat.length()
  let mut depth = 1
  let mut j = i + 1
  while j < n && depth > 0 {
    let code = pat.at(j).to_int()
    if code == '\\'.to_int() {
      j = j + 2
      continue
    }
    if code == '{'.to_int() {
      depth = depth + 1
    } else if code == '}'.to_int() {
      depth = depth - 1
      if depth == 0 {
        break
      }
    }
    j = j + 1
  }
  if depth != 0 {
    // No matching `}`: take `{` as a literal.
    let buf = StringBuilder::StringBuilder()
    buf.write_char('\\')
    buf.write_char('{')
    (buf.to_string(), 1)
  } else {
    let content = pat.exact_view(start=i + 1, end=j)
    let items = split_top_level(content)
    let buf = StringBuilder::StringBuilder()
    buf.write_string("(?:")
    let mut first = true
    for item in items {
      if !first {
        buf.write_char('|')
      } else {
        first = false
      }
      buf.write_string(translate_impl(item, pathname))
    }
    buf.write_char(')')
    (buf.to_string(), j + 1 - i)
  }
}

///|
/// Split a brace body on top-level commas (those not inside `[]` or `{}`).
fn split_top_level(s : StringView) -> Array[StringView] {
  let out : Array[StringView] = []
  let n = s.length()
  let mut start = 0
  let mut depth = 0
  let mut class_depth = 0
  let mut k = 0
  while k < n {
    let code = s.at(k).to_int()
    if code == '\\'.to_int() {
      k = k + 2
      continue
    }
    if code == '['.to_int() {
      class_depth = class_depth + 1
    } else if code == ']'.to_int() && class_depth > 0 {
      class_depth = class_depth - 1
    } else if class_depth == 0 && code == '{'.to_int() {
      depth = depth + 1
    } else if class_depth == 0 && code == '}'.to_int() && depth > 0 {
      depth = depth - 1
    } else if class_depth == 0 && depth == 0 && code == ','.to_int() {
      out.push(s.exact_view(start~, end=k))
      start = k + 1
    }
    k = k + 1
  }
  out.push(s.exact_view(start~, end=n))
  out
}

///|
/// Treat `\` as a path separator, so one pattern covers POSIX and Windows.
fn normalise_sep(s : String) -> String {
  let buf = StringBuilder::StringBuilder()
  for c in s {
    if c == '\\' {
      buf.write_char('/')
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}
