// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Parser::shorthand(self : Parser, c : Int32) -> @prop.CharSet {
  let ascii = self.flags.ascii ||
    self.dialect is Ecma262 ||
    (self.bytes_mode && !self.flags.unicode)
  match c {
    'd' | 'D' => if ascii { @prop.ascii_digit } else { @prop.digit() }
    's' | 'S' => if ascii { @prop.ascii_space } else { @prop.space() }
    'w' | 'W' => if ascii { @prop.ascii_word } else { @prop.word() }
    _ => @prop.CharSet::empty()
  }
}

///|
fn is_upper(c : Int32) -> Bool {
  c >= 'A'.to_int() && c <= 'Z'.to_int()
}

///|
fn horizontal_space(ascii : Bool) -> @prop.CharSet {
  if ascii {
    @prop.CharSet::of([(0x09, 0x09), (0x20, 0x20)])
  } else {
    @prop.CharSet::of([
      (0x09, 0x09),
      (0x20, 0x20),
      (0xA0, 0xA0),
      (0x1680, 0x1680),
      (0x180E, 0x180E),
      (0x2000, 0x200A),
      (0x202F, 0x202F),
      (0x205F, 0x205F),
      (0x3000, 0x3000),
    ])
  }
}

///|
fn vertical_space(ascii : Bool) -> @prop.CharSet {
  if ascii {
    @prop.CharSet::of([(0x0A, 0x0A), (0x0B, 0x0B), (0x0C, 0x0C), (0x0D, 0x0D)])
  } else {
    @prop.CharSet::of([
      (0x0A, 0x0A),
      (0x0B, 0x0B),
      (0x0C, 0x0C),
      (0x0D, 0x0D),
      (0x85, 0x85),
      (0x2028, 0x2028),
      (0x2029, 0x2029),
    ])
  }
}

///|
fn not_newline() -> @prop.CharSet {
  @prop.CharSet::single('\n'.to_int()).complement()
}

///|
fn Parser::property(
  self : Parser,
  rest : StringView,
  negate : Bool,
) -> (StringView, @prop.CharSet, Bool) raise Refused {
  if rest.length() == 0 || rest.at(0).to_int() != '{' {
    raise self.refuse(rest, "missing { after \\p")
  }
  let (name, after) = match
    self.read_until_close(rest.exact_view(start=1), '}') {
    None => raise self.refuse(rest, "missing }, unterminated property name")
    Some(pair) => pair
  }
  let mut view = name
  let mut neg = negate
  if view.length() > 0 && view.at(0).to_int() == '^' {
    neg = !neg
    view = view.exact_view(start=1)
  }
  match @prop.property(view) {
    None => raise self.refuse(rest, "unknown property '\{view.to_owned()}'")
    Some(set) => (after, set, neg)
  }
}

///|
fn Parser::folding_set(
  self : Parser,
  set : @prop.CharSet,
  negate : Bool,
) -> @prop.CharSet {
  let folded = if self.flags.ignorecase { set.fold() } else { set }
  if negate {
    folded.complement()
  } else {
    folded
  }
}

///|
fn Parser::named_list(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let (rest, name) = self.name(rest)
  match self.lists.get(name) {
    None => raise self.refuse(rest, "unknown list name '\{name}'")
    Some(items) => {
      self.named_lists[name] = items
      let branches : Array[Node] = []
      for item in items {
        branches.push(self.literal_text(item))
      }
      let node = if branches.length() == 1 {
        branches[0]
      } else {
        Alt(items=branches)
      }
      (rest, node)
    }
  }
}

///|
fn Parser::char_escape(
  self : Parser,
  rest : StringView,
  c : Int32,
  after : StringView,
) -> (StringView, Int32) raise Refused {
  match c {
    'n' => (after, '\n'.to_int())
    'r' => (after, '\r'.to_int())
    't' => (after, '\t'.to_int())
    'f' => (after, '\u{0c}'.to_int())
    'v' => (after, '\u{0b}'.to_int())
    'a' =>
      if self.dialect is Python {
        (after, 0x07)
      } else if self.dialect is Ecma262 &&
        (self.flags.unicode || self.flags.unicode_sets) {
        raise self.refuse(rest, "bad escape \\a")
      } else {
        (after, 'a'.to_int())
      }
    'e' =>
      if self.dialect is Python {
        (after, 0x1B)
      } else if self.dialect is Ecma262 &&
        (self.flags.unicode || self.flags.unicode_sets) {
        raise self.refuse(rest, "bad escape \\e")
      } else {
        (after, 'e'.to_int())
      }
    'x' =>
      match self.hex(after, 2) {
        None => raise self.refuse(rest, "incomplete escape \\x")
        Some((code, view)) => (view, code)
      }
    'u' => self.unicode_escape(rest, after)
    'U' =>
      if self.dialect is Python {
        match self.hex(after, 8) {
          None => raise self.refuse(rest, "incomplete escape \\U")
          Some((code, view)) => (view, code)
        }
      } else {
        (after, 'U'.to_int())
      }
    'c' =>
      if self.dialect is Ecma262 {
        if after.length() == 0 {
          raise self.refuse(rest, "invalid control escape")
        }
        let letter = after.at(0).to_int()
        let code = if letter >= 'a' && letter <= 'z' {
          letter - 'a'.to_int() + 1
        } else if letter >= 'A' && letter <= 'Z' {
          letter - 'A'.to_int() + 1
        } else {
          raise self.refuse(rest, "invalid control escape")
        }
        (after.exact_view(start=1), code)
      } else {
        (after, 'c'.to_int())
      }
    '0' | '1' | '2' | '3' | '4' | '5' | '6' | '7' | '8' | '9' =>
      self.digit_escape(rest, c, after)
    _ => {
      let letter = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
      let annex_b = self.dialect is Ecma262 &&
        !(self.flags.unicode || self.flags.unicode_sets)
      if letter && !annex_b {
        raise self.refuse(rest, "bad escape \\\{c.unsafe_to_char()}")
      }
      (after, c)
    }
  }
}

///|
fn Parser::digit_escape(
  self : Parser,
  rest : StringView,
  c : Int32,
  after : StringView,
) -> (StringView, Int32) raise Refused {
  if c == '0' {
    let mut digits = "0"
    let mut view = after
    let mut i = 0
    while i < 2 && view.length() > 0 && is_octal_digit(view.at(0).to_int()) {
      digits = digits + view.at(0).to_int().unsafe_to_char().to_string()
      view = view.exact_view(start=1)
      i += 1
    }
    return (view, octal(digits))
  }
  let mut digits = c.unsafe_to_char().to_string()
  let mut view = after
  if view.length() > 0 && is_octal_digit(view.at(0).to_int()) {
    digits = digits + view.at(0).to_int().unsafe_to_char().to_string()
    view = view.exact_view(start=1)
    if is_octal_digit(c) &&
      is_octal_digit(digits.at(1).to_int()) &&
      view.length() > 0 &&
      is_octal_digit(view.at(0).to_int()) {
      digits = digits + view.at(0).to_int().unsafe_to_char().to_string()
      view = view.exact_view(start=1)
      let code = octal(digits)
      if code > 0o377 {
        raise self.refuse(
          rest,
          "octal escape value \{digits} outside of range 0-0o377",
        )
      }
      return (view, code)
    }
  }
  let slot = match parse_int(digits[:]) {
    None => raise self.refuse(rest, "invalid group reference")
    Some(n) => n
  }
  if slot > self.groups || self.open.contains(slot) {
    raise self.refuse(rest, "invalid group reference \{slot}")
  }
  (view, slot)
}

///|
fn Parser::unicode_escape(
  self : Parser,
  rest : StringView,
  after : StringView,
) -> (StringView, Int32) raise Refused {
  let braced = self.dialect is Ecma262 &&
    (self.flags.unicode || self.flags.unicode_sets) &&
    after.length() > 0 &&
    after.at(0).to_int() == '{'
  if braced {
    return match self.read_until_close(after.exact_view(start=1), '}') {
      None => raise self.refuse(rest, "invalid Unicode escape")
      Some((hex, view)) =>
        match hex_to_int(hex) {
          None => raise self.refuse(rest, "invalid Unicode escape")
          Some(code) =>
            if code > 0x10FFFF {
              raise self.refuse(rest, "invalid Unicode escape")
            } else {
              (view, code)
            }
        }
    }
  }
  match self.hex(after, 4) {
    None =>
      if self.dialect is Ecma262 &&
        !(self.flags.unicode || self.flags.unicode_sets) {
        (after, 'u'.to_int())
      } else {
        raise self.refuse(rest, "incomplete escape \\u")
      }
    Some((code, view)) => (view, code)
  }
}
