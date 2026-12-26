// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A set of globs matched together — the workhorse behind an ignore file or a
/// list of include patterns.
///
/// Backed by a single-pass `@set.RegexSet` union automaton so matching scales
/// independently of the number of globs in the set.
struct GlobSet {
  raw : Array[String]
  set : @set.RegexSet
}

///|
/// Compile several patterns into one set.
pub fn GlobSet::compile(
  patterns : Array[String],
  ignorecase~ : Bool = false,
) -> GlobSet raise @moonregex.Refused {
  let raw : Array[String] = []
  let bodies : Array[String] = []
  for p in patterns {
    raw.push(p)
    let norm = normalise_sep(p)
    bodies.push(translate_impl(norm, true))
  }
  let flags = if ignorecase {
    @moonregex.Flags::new(ignorecase=true)
  } else {
    @moonregex.flags
  }
  let views = bodies.map(b => b[:])
  let set = @set.RegexSet::compile(views, flags~, dialect=@moonregex.python)
  GlobSet::{ raw, set, }
}

///|
/// Whether any pattern in the set matches `path`.
pub fn GlobSet::matches_any(
  self : GlobSet,
  path : String,
) -> Bool raise @moonregex.Refused {
  self.set.is_full_match(normalise_sep(path))
}

///|
/// The indices of every pattern in the set that matches `path`.
pub fn GlobSet::matches(
  self : GlobSet,
  path : String,
) -> Array[Int32] raise @moonregex.Refused {
  self.set.full_matches(normalise_sep(path)).to_array()
}

///|
/// The patterns the set was compiled from, in order.
pub fn GlobSet::patterns(self : GlobSet) -> Array[String] {
  self.raw.copy()
}
