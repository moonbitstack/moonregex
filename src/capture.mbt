// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Which group a value names: `Whole` for the whole match, `Num` for a
/// numbered parenthesis, `Name` for a named one.
///
/// This is the shape the methods work in. Callers do not have to build it —
/// `GroupKey` is implemented by `Int`, by `String` and by this type, so
/// `m.group(1)`, `m.group("year")` and `m.group(Whole)` are one call.
pub(all) enum Group {
  /// Group 0, the whole match.
  Whole
  /// A group by number; 1 is the first parenthesis, 0 the whole match.
  Num(n~ : Int32)
  /// A group by name.
  Name(n~ : String)
}

///|
/// What can name a group. Two implementations do the work: a number and a
/// name, so `m.group(1)` and `m.group("year")` are the same method.
///
/// The trait is open: a caller with its own key — a slot number in a table of
/// its own, say — implements it and the methods take it without a change here.
pub(open) trait GroupKey {
  fn to_group(Self) -> Group
}

///|
pub impl GroupKey for Int32 with fn to_group(self) -> Group {
  if self == 0 {
    Whole
  } else {
    Num(n=self)
  }
}

///|
pub impl GroupKey for String with fn to_group(self) -> Group {
  Name(n=self)
}

///|
pub impl GroupKey for Group with fn to_group(self) -> Group {
  self
}

///|
/// Map a group key to its slot, refusing keys the pattern does not have.
/// Under ECMA-262 ES2025 duplicate named groups across branches, returns the
/// participating slot if any branch matched.
fn Match::slot_of(self : Match, group : Group) -> Int32 raise @parse.Refused {
  match group {
    Whole => 0
    Num(n~) => {
      if n < 0 || n > self.pattern.groups() {
        raise @parse.Pattern(msg="no such group \{n}", at=0, line=1, column=1)
      }
      n
    }
    Name(n=name) =>
      match self.pattern.groupindex().get(name) {
        None =>
          raise @parse.Pattern(
            msg="no such group '\{name}'",
            at=0,
            line=1,
            column=1,
          )
        Some(slots) => {
          for s in slots {
            if self.result.spans[s].0 >= 0 {
              return s
            }
          }
          slots[0]
        }
      }
  }
}

///|
/// Code-point offset where the whole match begins.
pub fn[K : GroupKey] Match::start(
  self : Match,
  group : K,
) -> Int32 raise @parse.Refused {
  let slot = self.slot_of(group.to_group())
  self.result.spans[slot].0
}

///|
/// Code-point offset just past where the whole match ends.
pub fn[K : GroupKey] Match::end(
  self : Match,
  group : K,
) -> Int32 raise @parse.Refused {
  let slot = self.slot_of(group.to_group())
  self.result.spans[slot].1
}

///|
/// The `(start, end)` span of a group.
pub fn[K : GroupKey] Match::span(
  self : Match,
  group : K,
) -> (Int32, Int32) raise @parse.Refused {
  (self.start(group), self.end(group))
}

///|
/// The substring the group captured, or `default` if it took no part —
/// Python's `Match.group`.
pub fn[K : GroupKey] Match::group(
  self : Match,
  group : K,
  default? : String,
) -> String? raise @parse.Refused {
  let s = self.start(group)
  let e = self.end(group)
  if s < 0 || e < 0 {
    default
  } else {
    Some(slice_cp(self.text, s, e))
  }
}

///|
/// `m[1]` and `m["year"]` — indexing is `group`.
#alias("_[_]")
pub fn[K : GroupKey] Match::item(
  self : Match,
  key : K,
) -> String? raise @parse.Refused {
  self.group(key)
}

///|
/// Every capture of `group` as text, in the order they happened; an empty list
/// when the group took no part — `regex.Match.captures`.
pub fn[K : GroupKey] Match::captures(
  self : Match,
  group : K,
) -> Array[String] raise @parse.Refused {
  let out : Array[String] = []
  for pair in self.spans(group) {
    out.push(slice_cp(self.text, pair.0, pair.1))
  }
  out
}

///|
/// Every capture of `group` as a code-point span, in the order they happened;
/// an empty list when the group took no part — `regex.Match.spans`.
pub fn[K : GroupKey] Match::spans(
  self : Match,
  group : K,
) -> Array[(Int32, Int32)] raise @parse.Refused {
  let slot = self.slot_of(group.to_group())
  self.result.captures_history[slot].copy()
}

///|
/// The start offsets of every capture of `group`, in the order they happened —
/// the plural of `start`.
pub fn[K : GroupKey] Match::starts(
  self : Match,
  group : K,
) -> Array[Int32] raise @parse.Refused {
  let out : Array[Int32] = []
  for pair in self.spans(group) {
    out.push(pair.0)
  }
  out
}

///|
/// The end offsets of every capture of `group`, in the order they happened —
/// the plural of `end`.
pub fn[K : GroupKey] Match::ends(
  self : Match,
  group : K,
) -> Array[Int32] raise @parse.Refused {
  let out : Array[Int32] = []
  for pair in self.spans(group) {
    out.push(pair.1)
  }
  out
}

///|
/// Every capture of every group as text, group 0 first — `regex.Match.allcaptures`.
/// A group that took no part answers an empty list.
pub fn Match::allcaptures(self : Match) -> Array[Array[String]] {
  let out : Array[Array[String]] = []
  for g in 0..<=self.pattern.groups() {
    let items : Array[String] = []
    for pair in self.result.captures_history[g] {
      items.push(slice_cp(self.text, pair.0, pair.1))
    }
    out.push(items)
  }
  out
}

///|
/// Every capture of every group as a span, group 0 first — `regex.Match.allspans`.
pub fn Match::allspans(self : Match) -> Array[Array[(Int32, Int32)]] {
  let out : Array[Array[(Int32, Int32)]] = []
  for g in 0..<=self.pattern.groups() {
    out.push(self.result.captures_history[g].copy())
  }
  out
}

///|
/// Named groups to the text they captured — `regex.Match.capturesdict`.
pub fn Match::capturesdict(self : Match) -> Map[String, Array[String]] {
  let index = self.pattern.groupindex()
  let out : Map[String, Array[String]] = Map([])
  for k in index.keys() {
    let slots = index.get(k).unwrap()
    let items : Array[String] = []
    for slot in slots {
      for pair in self.result.captures_history[slot] {
        items.push(slice_cp(self.text, pair.0, pair.1))
      }
    }
    if items.length() > 0 {
      out[k] = items
    }
  }
  out
}

///|
/// All capturing groups (1..n) as strings, `None` for those that did not take
/// part — Python's `Match.groups`.
pub fn Match::groups(self : Match, default? : String) -> Array[String?] {
  let ng = self.pattern.groups()
  let out : Array[String?] = []
  for g = 1; g <= ng; g = g + 1 {
    let span = self.result.spans[g]
    if span.0 < 0 {
      out.push(default)
    } else {
      out.push(Some(slice_cp(self.text, span.0, span.1)))
    }
  }
  out
}

///|
/// Named groups to their captured strings, `default` filling those that took no
/// part — Python's `Match.groupdict`.
pub fn Match::groupdict(self : Match, default? : String) -> Map[String, String] {
  let index = self.pattern.groupindex()
  let out : Map[String, String] = Map([])
  for k in index.keys() {
    let slots = index.get(k).unwrap()
    let mut found : (Int32, Int32)? = None
    for s in slots {
      if self.result.spans[s].0 >= 0 {
        found = Some(self.result.spans[s])
        break
      }
    }
    match found {
      Some((s, e)) => out[k] = slice_cp(self.text, s, e)
      None => if default is Some(d) { out[k] = d }
    }
  }
  out
}

///|
/// The number of the highest group that took part, or `None` — Python's
/// `Match.lastindex`.
pub fn Match::lastindex(self : Match) -> Int32? {
  let spans = self.result.spans
  let mut i = spans.length() - 1
  while i >= 1 {
    if spans[i].0 >= 0 {
      return Some(i)
    }
    i -= 1
  }
  None
}

///|
/// The name of the group `lastindex` points at, or `None` — Python's
/// `Match.lastgroup`.
pub fn Match::lastgroup(self : Match) -> String? {
  match self.lastindex() {
    None => None
    Some(idx) => {
      let index = self.pattern.groupindex()
      for k in index.keys() {
        let slots = index.get(k).unwrap()
        if slots.contains(idx) {
          return Some(k)
        }
      }
      None
    }
  }
}
