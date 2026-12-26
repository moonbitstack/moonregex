// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// An escape outside a class: an assertion, a class shorthand, a literal, a
/// backreference, or one of the superset's constructs.
fn Parser::escape(
  self : Parser,
  rest : StringView,
) -> (StringView, Node, Bool) raise Refused {
  if rest.length() == 1 {
    raise self.refuse(rest, "bad escape (end of pattern)")
  }
  let c = rest.at(1).to_int()
  let after = rest.exact_view(start=2)
  match c {
    'A' => return (after, Anchor(anchor=TextStart), true)
    'Z' => return (after, Anchor(anchor=TextEnd), true)
    'b' =>
      return (
        after,
        Anchor(anchor=WordBoundary(negate=false, ascii=self.flags.ascii)),
        true,
      )
    'B' =>
      return (
        after,
        Anchor(anchor=WordBoundary(negate=true, ascii=self.flags.ascii)),
        true,
      )
    'd' | 'D' | 's' | 'S' | 'w' | 'W' => {
      let set = self.folding_set(self.shorthand(c), is_upper(c))
      return (after, Class(set~), false)
    }
    _ => ()
  }
  if self.dialect is Ecma262 && (c == 'p' || c == 'P') {
    if self.flags.unicode || self.flags.unicode_sets {
      return self.ecma_property_escape(rest, after, c == 'P')
    }
    return (after, Char(code=c), false)
  }
  if self.dialect is Python {
    match self.python_escape(rest, c, after) {
      Some(res) => return res
      None => ()
    }
  }
  if self.dialect is Ecma262 && c == 'k' {
    if after.length() == 0 || after.at(0).to_int() != '<' {
      raise self.refuse(rest, "invalid backreference")
    }
    let (after, name) = self.name(after.exact_view(start=1))
    match self.groupindex.get(name) {
      None => raise self.refuse(after, "invalid named capture group reference")
      Some(slots) =>
        return (
          after,
          Backref(
            slot=slots[0],
            icase=self.flags.ignorecase,
            fullcase=self.full_folding(),
          ),
          false,
        )
    }
  }
  if c >= '0' && c <= '9' {
    let mut digits = c.unsafe_to_char().to_string()
    let mut view = after
    while view.length() > 0 &&
          view.at(0).to_int() >= '0' &&
          view.at(0).to_int() <= '9' {
      digits = digits + view.at(0).to_int().unsafe_to_char().to_string()
      view = view.exact_view(start=1)
    }
    match parse_int(digits) {
      Some(n) =>
        if n >= 1 && n <= self.groups {
          return (
            view,
            Backref(
              slot=n,
              icase=self.flags.ignorecase,
              fullcase=self.full_folding(),
            ),
            false,
          )
        }
      None => ()
    }
  }
  let (after, code) = self.char_escape(rest, c, after)
  (after, self.literal(code), false)
}

///|
/// `\p{…}` / `\P{…}` under ECMA-262 `u` or `v`, supporting properties of
/// strings under `v` (`unicodeSets`) and forbidding negated string properties.
fn Parser::ecma_property_escape(
  self : Parser,
  rest : StringView,
  after : StringView,
  negate : Bool,
) -> (StringView, Node, Bool) raise Refused {
  if after.length() == 0 || after.at(0).to_int() != '{' {
    raise self.refuse(after, "missing { after \\p")
  }
  let (name, tail) = match
    self.read_until_close(after.exact_view(start=1), '}') {
    None => raise self.refuse(after, "missing }, unterminated property name")
    Some(pair) => pair
  }
  let mut view = name
  let mut neg = negate
  if view.length() > 0 && view.at(0).to_int() == '^' {
    neg = !neg
    view = view.exact_view(start=1)
  }
  if self.flags.unicode_sets {
    match @prop.string_property(view) {
      Some(sp) => {
        if neg {
          raise self.refuse(rest, "cannot negate property of strings")
        }
        let sset = @prop.StringSet::from_property(sp)
        let final_set = if self.flags.ignorecase { sset.fold() } else { sset }
        return (tail, StringClass(set=final_set), false)
      }
      None => ()
    }
  }
  match @prop.property(view) {
    None => raise self.refuse(after, "unknown property '\{view.to_owned()}'")
    Some(set) => (tail, Class(set=self.folding_set(set, neg)), false)
  }
}

///|
/// Python and mrab-regex superset escapes.
fn Parser::python_escape(
  self : Parser,
  rest : StringView,
  c : Int32,
  after : StringView,
) -> (StringView, Node, Bool)? raise Refused {
  match c {
    'z' => Some((after, Anchor(anchor=TextEnd), true))
    'G' => Some((after, Anchor(anchor=SearchAnchor), true))
    'K' => Some((after, Keep, true))
    'm' => Some((after, Anchor(anchor=WordStart), true))
    'M' => Some((after, Anchor(anchor=WordEnd), true))
    'h' => Some((after, Class(set=horizontal_space(self.flags.ascii)), false))
    'H' =>
      Some(
        (
          after,
          Class(set=horizontal_space(self.flags.ascii).complement()),
          false,
        ),
      )
    'v' =>
      if self.version is V1 {
        Some((after, Class(set=vertical_space(self.flags.ascii)), false))
      } else {
        None
      }
    'V' =>
      if self.version is V1 {
        Some(
          (
            after,
            Class(set=vertical_space(self.flags.ascii).complement()),
            false,
          ),
        )
      } else {
        None
      }
    'R' => Some((after, Class(set=vertical_space(self.flags.ascii)), false))
    'X' => Some((after, Grapheme, false))
    'p' | 'P' => {
      let (after, set, negate) = self.property(after, c == 'P')
      Some((after, Class(set=self.folding_set(set, negate)), false))
    }
    'L' => {
      let (after, node) = self.named_list(after)
      Some((after, node, false))
    }
    'g' => Some(self.python_g_backref(rest, after))
    'N' =>
      if after.length() > 0 && after.at(0).to_int() == '{' {
        let (name, view) = match
          self.read_until_close(after.exact_view(start=1), '}') {
          None => raise self.refuse(rest, "missing }, unterminated name")
          Some(pair) => pair
        }
        match @prop.char_of_name(name) {
          None =>
            raise self.refuse(
              rest,
              "unknown Unicode character name '\{name.to_owned()}'",
            )
          Some(code) => Some((view, self.literal(code), false))
        }
      } else {
        Some((after, Class(set=not_newline()), false))
      }
    'Q' => {
      let (view, items) = self.quote(after)
      Some((view, Seq(items~), false))
    }
    _ => None
  }
}

///|
fn Parser::python_g_backref(
  self : Parser,
  rest : StringView,
  after : StringView,
) -> (StringView, Node, Bool) raise Refused {
  if after.length() == 0 {
    raise self.refuse(rest, "missing delimiter in \\g")
  }
  let open = after.at(0).to_int()
  let close = if open == '<' {
    '>'.to_int()
  } else if open == '{' {
    '}'.to_int()
  } else {
    raise self.refuse(rest, "missing < or { in \\g")
  }
  let (after, name) = self.gref(after.exact_view(start=1), close)
  let slot = if name.length() > 0 && name.at(0).to_int() == '-' {
    match parse_int(name[:].exact_view(start=1)) {
      None => raise self.refuse(after, "invalid group reference '\{name}'")
      Some(mag) => {
        let slot = self.groups - mag + 1
        if slot < 1 || slot > self.groups {
          raise self.refuse(after, "invalid group reference '\{name}'")
        }
        slot
      }
    }
  } else {
    match parse_int(name[:]) {
      Some(n) =>
        if n > self.groups {
          raise self.refuse(after, "invalid group reference \{n}")
        } else {
          n
        }
      None =>
        match self.groupindex.get(name) {
          None => raise self.refuse(after, "unknown group name '\{name}'")
          Some(slots) => slots[0]
        }
    }
  }
  (
    after,
    Backref(slot~, icase=self.flags.ignorecase, fullcase=self.full_folding()),
    false,
  )
}
