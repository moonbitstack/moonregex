// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// What one item in a character class contributed.
priv enum ClassPart {
  One(code~ : Int32)
  Many(set~ : @prop.CharSet)
  Fixed(set~ : @prop.CharSet)
  Strings(set~ : @prop.StringSet)
}

///|
/// One operand of a class expression.
priv struct ClassOperand {
  raw : @prop.CharSet
  settled : @prop.CharSet
  strings : @prop.StringSet
}

///|
/// `[[:alpha:]]` and the rest of the POSIX set, ASCII by definition.
fn Parser::posix(
  self : Parser,
  rest : StringView,
) -> (@prop.CharSet, StringView)? {
  if self.dialect is Ecma262 {
    return None
  }
  let mut i = 2
  while i + 1 < rest.length() {
    if rest.at(i).to_int() == ':' && rest.at(i + 1).to_int() == ']' {
      break
    }
    i += 1
  }
  if i + 1 >= rest.length() {
    return None
  }
  let name = rest.exact_view(start=2, end=i).to_owned()
  match posix_set(name[:]) {
    None => None
    Some(set) => Some((set, rest.exact_view(start=i + 2)))
  }
}

///|
fn posix_set(name : StringView) -> @prop.CharSet? {
  let digits = @prop.CharSet::of([('0'.to_int(), '9'.to_int())])
  let lower = @prop.CharSet::of([('a'.to_int(), 'z'.to_int())])
  let upper = @prop.CharSet::of([('A'.to_int(), 'Z'.to_int())])
  let alpha = lower.union(upper)
  let alnum = alpha.union(digits)
  match name.to_owned() {
    "alnum" => Some(alnum)
    "alpha" => Some(alpha)
    "ascii" => Some(@prop.CharSet::of([(0, 0x7F)]))
    "blank" =>
      Some(
        @prop.CharSet::of([
          ('\t'.to_int(), '\t'.to_int()),
          (' '.to_int(), ' '.to_int()),
        ]),
      )
    "cntrl" => Some(@prop.CharSet::of([(0, 0x1F), (0x7F, 0x7F)]))
    "digit" => Some(digits)
    "graph" => Some(@prop.CharSet::of([(0x21, 0x7E)]))
    "lower" => Some(lower)
    "print" => Some(@prop.CharSet::of([(0x20, 0x7E)]))
    "punct" =>
      Some(
        @prop.CharSet::of([
          (0x21, 0x2F),
          (0x3A, 0x40),
          (0x5B, 0x60),
          (0x7B, 0x7E),
        ]),
      )
    "space" => Some(@prop.ascii_space)
    "upper" => Some(upper)
    "word" => Some(@prop.ascii_word)
    "xdigit" =>
      Some(
        @prop.CharSet::of([
          ('0'.to_int(), '9'.to_int()),
          ('a'.to_int(), 'f'.to_int()),
          ('A'.to_int(), 'F'.to_int()),
        ]),
      )
    _ => None
  }
}

///|
/// An escape inside a class: a shorthand, a property, `\q{…}` string
/// disjunction in ECMA-262 `v` mode, or a single character.
fn Parser::class_escape(
  self : Parser,
  rest : StringView,
) -> (StringView, ClassPart) raise Refused {
  if rest.length() == 1 {
    raise self.refuse(rest, "bad escape (end of pattern)")
  }
  let c = rest.at(1).to_int()
  let after = rest.exact_view(start=2)
  match c {
    'd' | 'D' | 's' | 'S' | 'w' | 'W' =>
      if is_upper(c) {
        (after, Fixed(set=self.folding_set(self.shorthand(c), true)))
      } else {
        (after, Many(set=self.shorthand(c)))
      }
    'q' =>
      if self.dialect is Ecma262 && self.flags.unicode_sets {
        self.class_string_disjunction(rest, after)
      } else if self.dialect is Ecma262 && !self.flags.unicode {
        (after, One(code=c))
      } else {
        raise self.refuse(rest, "bad escape \\q")
      }
    'p' | 'P' =>
      if self.dialect is Python ||
        (
          self.dialect is Ecma262 &&
          (self.flags.unicode || self.flags.unicode_sets)
        ) {
        self.class_property_escape(rest, after, c == 'P')
      } else {
        (after, One(code=c))
      }
    'b' => (after, One(code=0x08))
    'n' => (after, One(code='\n'.to_int()))
    'r' => (after, One(code='\r'.to_int()))
    't' => (after, One(code='\t'.to_int()))
    'f' => (after, One(code='\u{0c}'.to_int()))
    'v' => (after, One(code='\u{0b}'.to_int()))
    'a' =>
      if self.dialect is Python {
        (after, One(code=0x07))
      } else {
        (after, One(code='a'.to_int()))
      }
    'x' =>
      match self.hex(after, 2) {
        None => raise self.refuse(rest, "incomplete escape \\x")
        Some((code, view)) => (view, One(code~))
      }
    'u' => self.class_unicode_escape(rest, after)
    'U' =>
      if self.dialect is Python {
        match self.hex(after, 8) {
          None => raise self.refuse(rest, "incomplete escape \\U")
          Some((code, view)) => (view, One(code~))
        }
      } else {
        (after, One(code='U'.to_int()))
      }
    '0' | '1' | '2' | '3' | '4' | '5' | '6' | '7' => {
      let mut digits = c.unsafe_to_char().to_string()
      let mut view = after
      let mut i = 0
      while i < 2 && view.length() > 0 && is_octal_digit(view.at(0).to_int()) {
        digits = digits + view.at(0).to_int().unsafe_to_char().to_string()
        view = view.exact_view(start=1)
        i += 1
      }
      let code = octal(digits[:])
      if code > 0o377 {
        raise self.refuse(
          rest,
          "octal escape value \{digits} outside of range 0-0o377",
        )
      }
      (view, One(code~))
    }
    '8' | '9' => raise self.refuse(rest, "bad escape \\\{c.unsafe_to_char()}")
    _ => {
      let letter = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
      let annex_b = self.dialect is Ecma262 &&
        !(self.flags.unicode || self.flags.unicode_sets)
      if letter && !annex_b {
        raise self.refuse(rest, "bad escape \\\{c.unsafe_to_char()}")
      }
      (after, One(code=c))
    }
  }
}

///|
fn Parser::class_property_escape(
  self : Parser,
  rest : StringView,
  after : StringView,
  negate : Bool,
) -> (StringView, ClassPart) raise Refused {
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
  if self.dialect is Ecma262 && self.flags.unicode_sets {
    match @prop.string_property(view) {
      Some(sp) => {
        if neg {
          raise self.refuse(rest, "cannot negate property of strings")
        }
        return (tail, Strings(set=@prop.StringSet::from_property(sp)))
      }
      None => ()
    }
  }
  match @prop.property(view) {
    None => raise self.refuse(after, "unknown property '\{view.to_owned()}'")
    Some(set) =>
      if neg {
        (tail, Fixed(set=self.folding_set(set, true)))
      } else {
        (tail, Many(set~))
      }
  }
}

///|
/// `\q{abc|def}` string disjunction inside ECMA-262 `v` (`unicodeSets`) classes.
fn Parser::class_string_disjunction(
  self : Parser,
  rest : StringView,
  after : StringView,
) -> (StringView, ClassPart) raise Refused {
  if after.length() == 0 || after.at(0).to_int() != '{' {
    raise self.refuse(rest, "missing { after \\q")
  }
  let mut view = after.exact_view(start=1)
  let items : Array[String] = []
  let buf = StringBuilder::StringBuilder()
  let mut closed = false
  while view.length() > 0 {
    let ch_code = view.at(0).to_int()
    if ch_code == '}' {
      items.push(buf.to_string())
      view = view.exact_view(start=1)
      closed = true
      break
    }
    if ch_code == '|' {
      items.push(buf.to_string())
      buf.reset()
      view = view.exact_view(start=1)
      continue
    }
    if ch_code == '\\' {
      let (next, part) = self.class_escape(view)
      match part {
        One(code~) => buf.write_char(code.unsafe_to_char())
        _ => raise self.refuse(view, "invalid escape inside \\q{...}")
      }
      view = next
      continue
    }
    let (ch, next) = next_char(view)
    buf.write_char(ch)
    view = next
  }
  if !closed {
    raise self.refuse(rest, "unterminated \\q{...}")
  }
  let views : Array[StringView] = items.map(s => s[:])
  (
    view,
    Strings(set=@prop.StringSet::of_strings(views, icase=self.flags.ignorecase)),
  )
}

///|
fn Parser::class_unicode_escape(
  self : Parser,
  rest : StringView,
  after : StringView,
) -> (StringView, ClassPart) raise Refused {
  if self.dialect is Ecma262 &&
    (self.flags.unicode || self.flags.unicode_sets) &&
    after.length() > 0 &&
    after.at(0).to_int() == '{' {
    match self.read_until_close(after.exact_view(start=1), '}') {
      None => raise self.refuse(rest, "invalid Unicode escape")
      Some((hex, view)) =>
        match hex_to_int(hex) {
          None => raise self.refuse(rest, "invalid Unicode escape")
          Some(code) =>
            if code > 0x10FFFF {
              raise self.refuse(rest, "invalid Unicode escape")
            } else {
              (view, One(code~))
            }
        }
    }
  } else if self.dialect is Ecma262 &&
    !(self.flags.unicode || self.flags.unicode_sets) {
    match self.hex(after, 4) {
      Some((code, view)) => (view, One(code~))
      None => (after, One(code='u'.to_int()))
    }
  } else {
    match self.hex(after, 4) {
      None => raise self.refuse(rest, "incomplete escape \\u")
      Some((code, view)) => (view, One(code~))
    }
  }
}
