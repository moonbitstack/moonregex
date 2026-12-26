// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A group: `(…)`, with everything the `?` after the parenthesis can mean.
fn Parser::group(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let after = rest.exact_view(start=1)
  if self.depth >= self.nest_limit {
    raise self.refuse(rest, "pattern nests too deeply")
  }
  if after.length() == 0 {
    raise self.refuse(rest, "missing ), unterminated group")
  }
  if after.at(0).to_int() == '*' {
    return self.verb(after)
  }
  if after.at(0).to_int() != '?' {
    return self.capture(after, None)
  }
  if after.length() == 1 {
    raise self.refuse(rest, "unexpected end of pattern")
  }
  let ext = after.at(1).to_int()
  if ext == '|' {
    return self.branch_reset(after)
  }
  if ext == ':' {
    return self.scoped(after.exact_view(start=2))
  }
  if ext == '>' {
    let (view, body) = self.scoped(after.exact_view(start=2))
    return (view, Atomic(node=body))
  }
  if ext == '=' || ext == '!' {
    let positive = ext == '='
    let (view, body) = self.scoped(after.exact_view(start=2))
    return (view, Lookaround(node=body, look=Ahead(positive~)))
  }
  if ext == '<' &&
    after.length() > 2 &&
    (after.at(2).to_int() == '=' || after.at(2).to_int() == '!') {
    let positive = after.at(2).to_int() == '='
    let (view, body) = self.scoped(after.exact_view(start=3))
    return (view, Lookaround(node=body, look=Behind(positive~)))
  }
  if ext == 'P' {
    return self.python_group(after)
  }
  if ext == '(' {
    return self.conditional(after)
  }
  if ext == '#' {
    return match self.read_until_close(after.exact_view(start=2), ')') {
      None => raise self.refuse(rest, "missing ), unterminated comment")
      Some((_, view)) => (view, Empty)
    }
  }
  if ext == 'R' || (ext >= '1' && ext <= '9') || ext == '&' {
    return self.recursion(after)
  }
  if ext == 'i' ||
    ext == 'm' ||
    ext == 's' ||
    ext == 'a' ||
    ext == 'u' ||
    ext == 'x' ||
    ext == 'f' ||
    ext == 'b' ||
    ext == 'e' ||
    ext == 'p' ||
    ext == 'r' ||
    ext == 'w' ||
    ext == 'v' ||
    ext == '-' {
    if self.dialect is Ecma262 {
      let ok = ext == 'i' || ext == 'm' || ext == 's' || ext == '-'
      if !ok {
        raise self.refuse(rest, "invalid group")
      }
    }
    if self.dialect is Lexmatch && ext != 'i' {
      raise self.refuse(rest, "lexmatch spells only the i modifier: (?i:…)")
    }
    return self.scoped_flags(after)
  }
  if ext == '<' {
    return self.named(after.exact_view(start=2))
  }
  if ext == '\'' {
    if self.dialect is Ecma262 {
      return self.named_sq(after.exact_view(start=2))
    }
    raise self.refuse(rest, "unknown extension ?'")
  }
  raise self.refuse(rest, "unknown extension ?\{ext.unsafe_to_char()}")
}

///|
/// `(?|…)`: a branch-reset group.
fn Parser::branch_reset(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let base = self.groups
  let branches : Array[Node] = []
  self.depth += 1
  self.groups = base
  let (next, first) = self.sequence(rest.exact_view(start=2))
  let mut view = next
  branches.push(first)
  let mut max_slot = self.groups
  while view.length() > 0 && view.at(0).to_int() == '|' {
    self.groups = base
    let (nxt, branch) = self.sequence(view.exact_view(start=1))
    branches.push(branch)
    if self.groups > max_slot {
      max_slot = self.groups
    }
    view = nxt
  }
  self.groups = max_slot
  self.depth -= 1
  let view = self.close(view)
  (view, if branches.length() == 1 { branches[0] } else { Alt(items=branches) })
}

///|
fn Parser::scoped(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  self.depth += 1
  let (view, body) = self.alternation(rest)
  self.depth -= 1
  let view = self.close(view)
  (view, body)
}

///|
fn Parser::close(self : Parser, rest : StringView) -> StringView raise Refused {
  if rest.length() == 0 {
    raise self.refuse(rest, "missing ), unterminated group")
  }
  if rest.at(0).to_int() != ')' {
    raise self.refuse(rest, "unexpected character in group")
  }
  rest.exact_view(start=1)
}

///|
fn Parser::capture(
  self : Parser,
  rest : StringView,
  name : String?,
) -> (StringView, Node) raise Refused {
  self.groups += 1
  let slot = self.groups
  match name {
    None => ()
    Some(name) =>
      match self.groupindex.get(name) {
        None => self.groupindex[name] = [slot]
        Some(slots) => {
          if self.dialect is Python || self.dialect is Lexmatch {
            raise self.refuse(
              rest,
              "redefinition of group name '\{name}' as group \{slot}",
            )
          }
          self.groupindex[name] = slots + [slot]
        }
      }
  }
  self.open.push(slot)
  self.depth += 1
  let (view, body) = self.alternation(rest)
  self.depth -= 1
  ignore(self.open.pop())
  let view = self.close(view)
  (view, Group(slot~, node=body))
}

///|
fn Parser::named(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let (rest, name) = self.name(rest)
  self.capture(rest, Some(name))
}

///|
fn Parser::named_sq(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let mut i = 0
  while i < rest.length() && is_name_char(rest.at(i).to_int()) {
    i += 1
  }
  if i == 0 || i >= rest.length() || rest.at(i).to_int() != '\'' {
    raise self.refuse(rest, "missing ', unterminated name")
  }
  let name = rest.exact_view(end=i).to_owned()
  self.capture(rest.exact_view(start=i + 1), Some(name))
}

///|
fn Parser::python_group(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  if rest.length() < 3 {
    raise self.refuse(rest, "unknown extension ?P")
  }
  let c = rest.at(2).to_int()
  if c == '<' {
    let (rest, name) = self.name(rest.exact_view(start=3))
    return self.capture(rest, Some(name))
  }
  if c == '=' {
    let (rest, name) = self.name_close(rest.exact_view(start=3))
    let slot = match self.groupindex.get(name) {
      None => raise self.refuse(rest, "unknown group name '\{name}'")
      Some(slots) => slots[0]
    }
    return (
      rest,
      Backref(slot~, icase=self.flags.ignorecase, fullcase=self.full_folding()),
    )
  }
  if c == '>' {
    let (view, name) = self.name_close(rest.exact_view(start=3))
    match self.groupindex.get(name) {
      None => raise self.refuse(rest, "unknown group name '\{name}'")
      Some(_) => ()
    }
    return (view, Recurse(target=Named(name~)))
  }
  raise self.refuse(rest, "unknown extension ?P\{c.unsafe_to_char()}")
}
