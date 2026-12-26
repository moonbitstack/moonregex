// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Where the parser is, and what it has learned so far.
priv struct Parser {
  src : StringView
  rest : StringView
  dialect : Dialect
  mut version : Version
  mut flags : Flags
  mut groups : Int32
  groupindex : Map[String, Array[Int32]]
  named_lists : Map[String, Array[String]]
  lists : Map[String, Array[String]]
  open : Array[Int32]
  mut depth : Int32
  nest_limit : Int32
  bytes_mode : Bool
}

///|
/// How deep groups may nest before the parser refuses by default.
const MAX_DEPTH = 64

///|
/// Whitespace and `#` comments, which the `x` flag makes insignificant
/// everywhere but inside a class.
fn Parser::skip_space(self : Parser, rest : StringView) -> StringView {
  if !self.flags.verbose {
    return rest
  }
  let mut view = rest
  let mut going = true
  while going && view.length() > 0 {
    match view.at(0).to_int() {
      ' ' | '\t' | '\n' | '\r' | '\u{0c}' | '\u{0b}' =>
        view = view.exact_view(start=1)
      '#' => {
        let mut i = 0
        while i < view.length() && view.at(i).to_int() != '\n' {
          i += 1
        }
        view = view.exact_view(start=i)
      }
      _ => going = false
    }
  }
  view
}

///|
/// Read decimal digits starting at `from`, and where reading stopped.
fn Parser::digits(
  _self : Parser,
  text : StringView,
  from : Int32,
) -> (Int32, Int32)? {
  let mut i = from
  let mut value : Int32? = None
  while i < text.length() {
    let c = text.at(i).to_int()
    if c < '0'.to_int() || c > '9'.to_int() {
      break
    }
    value = Some(value.unwrap_or(0) * 10 + (c - '0'.to_int()))
    i += 1
  }
  match value {
    None => None
    Some(v) => Some((v, i))
  }
}

///|
/// Decimal digits as a number.
fn parse_int(text : StringView) -> Int32? {
  let mut value = 0
  let mut seen = false
  for c in text {
    if c < '0' || c > '9' {
      return None
    }
    value = value * 10 + (c.to_int() - '0'.to_int())
    seen = true
  }
  if seen {
    Some(value)
  } else {
    None
  }
}

///|
/// Read up to the first `close`, returning what was between and what follows
/// it. `None` when there is no closing character at all.
fn Parser::read_until_close(
  _self : Parser,
  rest : StringView,
  close : Int32,
) -> (StringView, StringView)? {
  let mut i = 0
  while i < rest.length() {
    if rest.at(i).to_int() == close {
      return Some((rest.exact_view(end=i), rest.exact_view(start=i + 1)))
    }
    i += 1
  }
  None
}

///|
/// Whether full case folding is in force here: case-insensitive matching that
/// folds over more than one character as well as one.
fn Parser::full_folding(self : Parser) -> Bool {
  self.flags.ignorecase &&
  self.flags.fullcase &&
  !self.flags.ascii &&
  self.dialect is Python
}

///|
/// One literal code point as a node: a plain `Char`, a class closed under the
/// simple fold when `i` is on, or a folded run when `f` is on too.
fn Parser::literal(self : Parser, code : Int32) -> Node {
  if self.full_folding() {
    Fold(fold=@prop.fold_code(code))
  } else if self.flags.ignorecase {
    if self.bytes_mode && !self.flags.unicode {
      Class(set=ascii_fold_set(code))
    } else {
      Class(set=@prop.CharSet::single(code).fold())
    }
  } else {
    Char(code~)
  }
}

///|
fn ascii_fold_set(code : Int32) -> @prop.CharSet {
  if code >= 'a'.to_int() && code <= 'z'.to_int() {
    @prop.CharSet::of([(code, code), (code - 32, code - 32)])
  } else if code >= 'A'.to_int() && code <= 'Z'.to_int() {
    @prop.CharSet::of([(code, code), (code + 32, code + 32)])
  } else {
    @prop.CharSet::single(code)
  }
}

///|
/// A whole literal string as one node: one folded run under full folding, and
/// the same nodes a reader of the pattern would have written otherwise.
fn Parser::literal_text(self : Parser, text : StringView) -> Node {
  if self.full_folding() {
    return Fold(fold=@prop.fold_text(text))
  }
  let chars : Array[Node] = []
  for c in text {
    chars.push(self.literal(c.to_int()))
  }
  let chars = merge_folds(chars)
  if chars.length() == 1 {
    chars[0]
  } else {
    Seq(items=chars)
  }
}

///|
/// Join neighbouring folded runs into one.
fn merge_folds(items : Array[Node]) -> Array[Node] {
  let out : Array[Node] = []
  for item in items {
    if out.length() > 0 {
      match (out[out.length() - 1], item) {
        (Fold(fold=left), Fold(fold=right)) => {
          out[out.length() - 1] = Fold(fold=left + right)
          continue
        }
        _ => ()
      }
    }
    out.push(item)
  }
  out
}

///|
/// The first code point of a view, and the view past it.
fn next_char(rest : StringView) -> (Char, StringView) {
  let mut width = 1
  if rest.length() > 1 {
    let c = rest.at(0).to_int()
    if c >= 0xD800 && c <= 0xDBFF {
      let c2 = rest.at(1).to_int()
      if c2 >= 0xDC00 && c2 <= 0xDFFF {
        width = 2
      }
    }
  }
  let code = if width == 2 {
    0x10000 +
    ((rest.at(0).to_int() - 0xD800) << 10) +
    (rest.at(1).to_int() - 0xDC00)
  } else {
    rest.at(0).to_int()
  }
  (code.unsafe_to_char(), rest.exact_view(start=width))
}

///|
/// Read a `\Q…\E` quoted run into a sequence of literal nodes.
fn Parser::quote(self : Parser, rest : StringView) -> (StringView, Array[Node]) {
  let items : Array[Node] = []
  let mut view = rest
  while view.length() > 0 {
    if view.at(0).to_int() == '\\' &&
      view.length() > 1 &&
      view.at(1).to_int() == 'E'.to_int() {
      view = view.exact_view(start=2)
      break
    }
    let (ch, next) = next_char(view)
    items.push(self.literal(ch.to_int()))
    view = next
  }
  (view, merge_folds(items))
}

///|
/// Read `name>` and return the view past it and the name.
fn Parser::name(
  self : Parser,
  rest : StringView,
) -> (StringView, String) raise Refused {
  let mut i = 0
  while i < rest.length() && is_name_char(rest.at(i).to_int()) {
    i += 1
  }
  if i == 0 || i >= rest.length() || rest.at(i).to_int() != '>' {
    raise self.refuse(rest, "missing >, unterminated name")
  }
  if rest.at(0).to_int() >= '0'.to_int() && rest.at(0).to_int() <= '9'.to_int() {
    raise self.refuse(rest, "bad character in group name")
  }
  (rest.exact_view(start=i + 1), rest.exact_view(end=i).to_owned())
}

///|
/// Like `name`, but the name is closed by `)`.
fn Parser::name_close(
  self : Parser,
  rest : StringView,
) -> (StringView, String) raise Refused {
  let mut i = 0
  while i < rest.length() && is_name_char(rest.at(i).to_int()) {
    i += 1
  }
  if i == 0 || i >= rest.length() || rest.at(i).to_int() != ')' {
    raise self.refuse(rest, "missing ), unterminated name")
  }
  (rest.exact_view(start=i + 1), rest.exact_view(end=i).to_owned())
}

///|
/// Read a group reference up to `close` (`>` or `}`): a name, a number, or `-n`.
fn Parser::gref(
  self : Parser,
  rest : StringView,
  close : Int32,
) -> (StringView, String) raise Refused {
  let mut i = 0
  while i < rest.length() {
    let c = rest.at(i).to_int()
    if c == close {
      break
    }
    if !(is_name_char(c) || c == '-') {
      raise self.refuse(rest, "bad character in group reference")
    }
    i += 1
  }
  if i == 0 || i >= rest.length() || rest.at(i).to_int() != close {
    raise self.refuse(rest, "unterminated group reference")
  }
  (rest.exact_view(start=i + 1), rest.exact_view(end=i).to_owned())
}

///|
fn is_name_char(c : Int32) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_'
}

///|
fn is_octal_digit(c : Int32) -> Bool {
  c >= '0' && c <= '7'
}

///|
fn octal(digits : StringView) -> Int32 {
  let mut value = 0
  for c in digits {
    value = value * 8 + (c.to_int() - '0'.to_int())
  }
  value
}

///|
/// Read exactly `n` hex digits.
fn Parser::hex(
  _self : Parser,
  rest : StringView,
  n : Int32,
) -> (Int32, StringView)? {
  if rest.length() < n {
    return None
  }
  let mut code = 0
  let mut i = 0
  while i < n {
    let c = rest.at(i).to_int()
    let digit = if c >= '0' && c <= '9' {
      c - '0'.to_int()
    } else if c >= 'a' && c <= 'f' {
      c - 'a'.to_int() + 10
    } else if c >= 'A' && c <= 'F' {
      c - 'A'.to_int() + 10
    } else {
      return None
    }
    code = code * 16 + digit
    i += 1
  }
  Some((code, rest.exact_view(start=n)))
}

///|
/// Hex digits as a code point, for the `\u{…}` form.
fn hex_to_int(hex : StringView) -> Int32? {
  if hex.length() == 0 {
    return None
  }
  let mut code = 0
  for c in hex {
    let digit = if c.to_int() >= '0' && c.to_int() <= '9' {
      c.to_int() - '0'.to_int()
    } else if c.to_int() >= 'a' && c.to_int() <= 'f' {
      c.to_int() - 'a'.to_int() + 10
    } else if c.to_int() >= 'A' && c.to_int() <= 'F' {
      c.to_int() - 'A'.to_int() + 10
    } else {
      return None
    }
    code = code * 16 + digit
  }
  Some(code)
}
