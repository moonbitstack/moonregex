// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Turn a shell/fnmatch pattern into a regex fragment (no anchors).
///
/// `*` and `?` become `.*` and `.`; `[...]` becomes a character class (with `!`
/// or `^` for negation); `{a,b,c}` becomes an alternation; and `\` escapes the
/// next character. This is the `fnmatch` reading, where `*` may cross a path
/// separator.
pub fn translate(pattern : StringView) -> String {
  translate_impl(pattern, false)
}

///|
/// Whether `name` matches the shell pattern `pat`.
///
/// By default the match is case-sensitive (POSIX `fnmatch`). Pass
/// `ignorecase=true` to fold case first, the way `fnmatch` does on a
/// case-insensitive filesystem.
pub fn fnmatch(
  name : String,
  pat : StringView,
  ignorecase~ : Bool = false,
) -> Bool raise @moonregex.Refused {
  let re = "^" + translate_impl(pat, false) + "$"
  let flags = if ignorecase {
    @moonregex.Flags::new(ignorecase=true)
  } else {
    @moonregex.flags
  }
  @moonregex.full(re, name, flags~) is Some(_)
}

///|
/// `fnmatch` without any case folding — an exact, case-sensitive match.
pub fn fnmatchcase(
  name : String,
  pat : StringView,
) -> Bool raise @moonregex.Refused {
  fnmatch(name, pat, ignorecase=false)
}

///|
/// The names that match `pat`, in the order given (Python's `fnmatch.filter`).
pub fn filter(
  names : Array[String],
  pat : StringView,
  ignorecase~ : Bool = false,
) -> Array[String] raise @moonregex.Refused {
  let re = "^" + translate_impl(pat, false) + "$"
  let flags = if ignorecase {
    @moonregex.Flags::new(ignorecase=true)
  } else {
    @moonregex.flags
  }
  let p = @moonregex.compile(re, flags~, dialect=@moonregex.python)
  let out : Array[String] = []
  for name in names {
    if p.full(name) is Some(_) {
      out.push(name)
    }
  }
  out
}

///|
/// A compiled glob: a pattern plus the regex it became.
struct Glob {
  pattern : String
  regex : @moonregex.Pattern
}

///|
/// Compile a path glob.
///
/// `*` matches a run of characters that are not separators; `**` matches a run
/// that may include them (zero or more path segments); `?` matches one
/// non-separator character; `[...]` is a character class; `{a,b}` is an
/// alternation; and `\` escapes the next character. Both `/` and `\` are treated
/// as separators, so Windows and POSIX paths match the same pattern.
pub fn Glob::compile(
  pattern : StringView,
  ignorecase~ : Bool = false,
) -> Glob raise @moonregex.Refused {
  let norm = normalise_sep(pattern.to_owned())
  let body = translate_impl(norm, true)
  let re = "^" + body + "$"
  let flags = if ignorecase {
    @moonregex.Flags::new(ignorecase=true)
  } else {
    @moonregex.flags
  }
  let p = @moonregex.compile(re, flags~, dialect=@moonregex.python)
  Glob::{ pattern: pattern.to_owned(), regex: p, }
}

///|
/// Whether `path` matches the glob, as a whole anchored match.
pub fn Glob::matches(
  self : Glob,
  path : String,
) -> Bool raise @moonregex.Refused {
  let p = normalise_sep(path)
  self.regex.full(p) is Some(_)
}

///|
/// The pattern this glob was compiled from.
pub fn Glob::pattern(self : Glob) -> String {
  self.pattern
}

///|
/// Match one `path` against one glob `pattern` (compiling the pattern inline).
pub fn match_path(
  path : String,
  pattern : StringView,
  ignorecase~ : Bool = false,
) -> Bool raise @moonregex.Refused {
  Glob::compile(pattern, ignorecase~).matches(path)
}

///|
/// The paths that match the glob `pattern`, in the order given.
pub fn filter_paths(
  paths : Array[String],
  pattern : StringView,
  ignorecase~ : Bool = false,
) -> Array[String] raise @moonregex.Refused {
  let g = Glob::compile(pattern, ignorecase~)
  let out : Array[String] = []
  for p in paths {
    if g.matches(p) {
      out.push(p)
    }
  }
  out
}
