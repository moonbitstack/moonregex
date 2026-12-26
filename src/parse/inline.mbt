// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// `(?flags:…)` and `(?flags-flags:…)`: a group with its own flags.
fn Parser::scoped_flags(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let mut i = 1
  let on : Array[String] = []
  let off : Array[String] = []
  let mut target = on
  let mut colon = false
  while i < rest.length() {
    let c = rest.at(i).to_int()
    if c == ':' {
      colon = true
      i += 1
      break
    }
    if c == '-' {
      target = off
      i += 1
      continue
    }
    if !(c >= 'a' && c <= 'z') {
      break
    }
    target.push(c.unsafe_to_char().to_string())
    i += 1
  }
  if !colon {
    raise self.refuse(rest, "missing :")
  }
  let body = rest.exact_view(start=i)
  let before = self.flags
  self.flags = self.apply_inline(body, before, on, off)
  self.depth += 1
  let (view, node) = self.alternation(body)
  self.depth -= 1
  self.flags = before
  let view = self.close(view)
  (view, node)
}

///|
/// Global inline flags, read only at the very start of a pattern: `(?i)`,
/// `(?ims)`, `(?V1)`, and under byte mode `(?-u)`.
fn Parser::global_flags(
  self : Parser,
  rest : StringView,
) -> StringView raise Refused {
  if rest.length() < 3 ||
    rest.at(0).to_int() != '(' ||
    rest.at(1).to_int() != '?' {
    return rest
  }
  let mut i = 2
  let on : Array[String] = []
  let off : Array[String] = []
  let mut neg = false
  while i < rest.length() {
    let c = rest.at(i).to_int()
    if c == 'V' && !neg && i + 1 < rest.length() {
      let digit = rest.at(i + 1).to_int()
      if digit == '0' || digit == '1' {
        on.push("V" + digit.unsafe_to_char().to_string())
        i += 2
        continue
      }
    }
    if c == '-' && self.bytes_mode && !neg {
      neg = true
      i += 1
      continue
    }
    if c == ')' {
      if on.length() == 0 && off.length() == 0 {
        return rest
      }
      self.flags = self.apply_inline(rest, self.flags, on, off)
      self.version = self.flags.version
      return rest.exact_view(start=i + 1)
    }
    if c == ':' || c == '-' || !(c >= 'a' && c <= 'z') {
      return rest
    }
    if neg {
      off.push(c.unsafe_to_char().to_string())
    } else {
      on.push(c.unsafe_to_char().to_string())
    }
    i += 1
  }
  rest
}

///|
fn Parser::apply_inline(
  self : Parser,
  cursor : StringView,
  base : Flags,
  on : Array[String],
  off : Array[String],
) -> Flags raise Refused {
  let mut flags = base
  if self.dialect is Ecma262 {
    for letter in on {
      if letter != "i" && letter != "m" && letter != "s" {
        raise self.refuse(cursor, "invalid modifiers")
      }
    }
    for letter in off {
      if letter != "i" && letter != "m" && letter != "s" {
        raise self.refuse(cursor, "invalid modifiers")
      }
    }
    if on.length() == 0 && off.length() == 0 {
      raise self.refuse(cursor, "invalid modifiers")
    }
    for letter in on {
      for other in off {
        if letter == other {
          raise self.refuse(cursor, "invalid modifiers")
        }
      }
    }
    for i = 0; i < on.length(); i = i + 1 {
      for j = i + 1; j < on.length(); j = j + 1 {
        if on[i] == on[j] {
          raise self.refuse(cursor, "invalid modifiers")
        }
      }
    }
    for i = 0; i < off.length(); i = i + 1 {
      for j = i + 1; j < off.length(); j = j + 1 {
        if off[i] == off[j] {
          raise self.refuse(cursor, "invalid modifiers")
        }
      }
    }
  }
  for letter in on {
    flags = self.set_inline(cursor, flags, letter, true)
  }
  for letter in off {
    flags = self.set_inline(cursor, flags, letter, false)
  }
  flags
}

///|
fn Parser::set_inline(
  self : Parser,
  cursor : StringView,
  flags : Flags,
  letter : String,
  value : Bool,
) -> Flags raise Refused {
  let refuse = fn(msg : String) -> Refused { self.refuse(cursor, msg) }
  match letter {
    "V0" =>
      if self.dialect is Python {
        { ..flags, version: V0, }
      } else {
        raise refuse("bad inline flags: the behaviour set is Python only")
      }
    "V1" =>
      if self.dialect is Python {
        { ..flags, version: V1, fullcase: true, }
      } else {
        raise refuse("bad inline flags: the behaviour set is Python only")
      }
    "i" => { ..flags, ignorecase: value, }
    "m" => { ..flags, multiline: value, }
    "s" => { ..flags, dotall: value, }
    "a" => { ..flags, ascii: value, }
    "u" =>
      if self.dialect is Ecma262 {
        { ..flags, unicode: value, }
      } else if self.bytes_mode {
        { ..flags, unicode: value, ascii: !value, }
      } else if value {
        { ..flags, unicode: true, }
      } else {
        raise refuse("bad inline flags: cannot use 'u' flag with a str pattern")
      }
    "x" =>
      if self.dialect is Ecma262 {
        raise refuse("bad inline flags: ECMA-262 has no verbose flag")
      } else {
        { ..flags, verbose: value, }
      }
    "f" => { ..flags, fullcase: value, }
    "b" => { ..flags, bestmatch: value, }
    "e" => { ..flags, enhancematch: value, }
    "p" => { ..flags, posix: value, }
    "r" => { ..flags, reverse: value, }
    "w" => { ..flags, word: value, }
    "v" =>
      if self.dialect is Ecma262 {
        { ..flags, unicode_sets: value, }
      } else {
        raise refuse("bad inline flags: 'v' is ECMA-262 only")
      }
    "L" =>
      raise refuse("bad inline flags: cannot use 'L' flag with a str pattern")
    _ => raise refuse("bad inline flags: unknown flag '\{letter}'")
  }
}
