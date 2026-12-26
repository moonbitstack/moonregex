// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Parser::conditional(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let head = rest.exact_view(start=2)
  let (cond, view) = if head.length() > 0 && head.at(0).to_int() == '?' {
    let ((body, look), view) = self.look_cond(head)
    (Cond::ByLook(node=body, look~), view)
  } else if head.length() > 0 && head.at(0).to_int() == 'R' {
    self.recurse_cond(rest, head)
  } else if head.length() > 6 && head.exact_view(end=6).to_owned() == "DEFINE" {
    let view = self.close(head.exact_view(start=6))
    self.depth += 1
    let (view, body) = self.alternation(view)
    self.depth -= 1
    let view = self.close(view)
    return (view, Define(node=body))
  } else {
    let mut i = 0
    while i < head.length() && is_name_char(head.at(i).to_int()) {
      i += 1
    }
    if i == 0 || i >= head.length() || head.at(i).to_int() != ')' {
      raise self.refuse(rest, "bad character in group name")
    }
    let text = head.exact_view(end=i).to_owned()
    let view = head.exact_view(start=i + 1)
    if text.at(0).to_int() >= '0' && text.at(0).to_int() <= '9' {
      let slot = match parse_int(text[:]) {
        None => raise self.refuse(rest, "invalid group reference")
        Some(n) => n
      }
      if slot > self.groups {
        raise self.refuse(rest, "invalid group reference \{slot}")
      }
      (Cond::ByGroup(slot~), view)
    } else {
      match self.groupindex.get(text) {
        None => raise self.refuse(rest, "unknown group name '\{text}'")
        Some(slots) => (Cond::ByGroup(slot=slots[0]), view)
      }
    }
  }
  let (view, yes) = self.sequence(view)
  let (no, view) = if view.length() > 0 && view.at(0).to_int() == '|' {
    let (view, no) = self.sequence(view.exact_view(start=1))
    if view.length() > 0 && view.at(0).to_int() == '|' {
      raise self.refuse(view, "conditional backref with more than two branches")
    }
    (Some(no), view)
  } else {
    (None, view)
  }
  let view = self.close(view)
  (view, Cond(probe=cond, yes~, no~))
}

///|
fn Parser::recurse_cond(
  self : Parser,
  rest : StringView,
  head : StringView,
) -> (Cond, StringView) raise Refused {
  let after = head.exact_view(start=1)
  if after.length() == 0 {
    raise self.refuse(rest, "bad condition (?(R)")
  }
  let c = after.at(0).to_int()
  if c == ')' {
    return (Cond::ByRecurse(target=AnyRecursion), after.exact_view(start=1))
  }
  if c == '&' {
    let (view, name) = self.name_close(after.exact_view(start=1))
    match self.groupindex.get(name) {
      None => raise self.refuse(rest, "unknown group name '\{name}'")
      Some(_) => ()
    }
    return (Cond::ByRecurse(target=NamedRecursion(name~)), view)
  }
  let (slot, after2) = match self.digits(after, 0) {
    None => raise self.refuse(rest, "bad condition (?(R")
    Some(pair) => pair
  }
  if slot > self.groups {
    raise self.refuse(rest, "invalid group reference \{slot}")
  }
  let view = self.close(after.exact_view(start=after2))
  (Cond::ByRecurse(target=GroupRecursion(slot~)), view)
}

///|
fn Parser::look_cond(
  self : Parser,
  rest : StringView,
) -> ((Node, Look), StringView) raise Refused {
  let mut width = 1
  if rest.length() > 1 && rest.at(1).to_int() == '<' {
    width = 2
    if rest.length() > 2 &&
      (rest.at(2).to_int() == '=' || rest.at(2).to_int() == '!') {
      width = 3
    }
  }
  if rest.length() < width + 1 {
    raise self.refuse(rest, "unknown extension ?<")
  }
  let positive = rest.at(width - 1).to_int() == '='
  let behind = width >= 2 && rest.at(1).to_int() == '<'
  self.depth += 1
  let (view, body) = self.alternation(rest.exact_view(start=width))
  self.depth -= 1
  let view = self.close(view)
  let look = if behind { Behind(positive~) } else { Ahead(positive~) }
  ((body, look), view)
}

///|
fn Parser::recursion(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  if rest.length() < 2 {
    raise self.refuse(rest, "unknown extension ?")
  }
  let c = rest.at(1).to_int()
  if c == 'R' {
    let view = self.close(rest.exact_view(start=2))
    return (view, Recurse(target=Whole))
  }
  if c == '&' {
    let (view, name) = self.name_close(rest.exact_view(start=2))
    match self.groupindex.get(name) {
      None => raise self.refuse(rest, "unknown group name '\{name}'")
      Some(_) => ()
    }
    return (view, Recurse(target=Named(name~)))
  }
  let (slot, after) = match self.digits(rest, 1) {
    None => raise self.refuse(rest, "invalid group reference")
    Some(pair) => pair
  }
  if slot > self.groups {
    raise self.refuse(rest, "invalid group reference \{slot}")
  }
  let view = self.close(rest.exact_view(start=after))
  (view, Recurse(target=Group(slot~)))
}

///|
fn Parser::verb(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  match self.read_until_close(rest.exact_view(start=1), ')') {
    None => raise self.refuse(rest, "unterminated verb")
    Some((inner, view)) => {
      let mut colon = -1
      let mut k = 0
      while k < inner.length() {
        if inner.at(k).to_int() == ':' {
          colon = k
          break
        }
        k = k + 1
      }
      let (name, arg) = if colon < 0 {
        (inner, None)
      } else {
        (inner.exact_view(end=colon), Some(inner.exact_view(start=colon + 1)))
      }
      let kind = match name.to_owned() {
        "ACCEPT" => VerbKind::Accept
        "FAIL" | "F" => VerbKind::Fail
        "COMMIT" => VerbKind::Commit
        "PRUNE" => VerbKind::Prune(name=arg.map(v => v.to_owned()))
        "SKIP" => VerbKind::Skip(name=arg.map(v => v.to_owned()))
        "THEN" => VerbKind::Then(name=arg.map(v => v.to_owned()))
        "MARK" =>
          match arg {
            None => raise self.refuse(rest, "(*MARK) needs a name")
            Some(a) => VerbKind::Mark(name=a.to_owned())
          }
        ":" =>
          match arg {
            None => raise self.refuse(rest, "(*:MARK) needs a name")
            Some(a) => VerbKind::Mark(name=a.to_owned())
          }
        "LIMIT_MATCH" =>
          match arg {
            None => raise self.refuse(rest, "(*LIMIT_MATCH) needs a number")
            Some(a) => VerbKind::LimitMatch(n=self.verb_number(rest, a))
          }
        "LIMIT_RECURSION" =>
          match arg {
            None => raise self.refuse(rest, "(*LIMIT_RECURSION) needs a number")
            Some(a) => VerbKind::LimitRecursion(n=self.verb_number(rest, a))
          }
        "VERSION" => VerbKind::Version
        "FENCE" => VerbKind::Fence
        other => raise self.refuse(rest, "unknown verb (*\{other})")
      }
      (view, Verb(kind~))
    }
  }
}

///|
fn Parser::verb_number(
  self : Parser,
  rest : StringView,
  arg : StringView,
) -> Int32 raise Refused {
  if arg.length() == 0 {
    raise self.refuse(rest, "verb needs a number")
  }
  match parse_int(arg) {
    None =>
      raise self.refuse(rest, "verb needs a number, got '\{arg.to_owned()}'")
    Some(n) =>
      if n < 0 {
        raise self.refuse(rest, "verb number must not be negative")
      } else {
        n
      }
  }
}
