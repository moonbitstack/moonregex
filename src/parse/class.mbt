// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// `[…]`, with negation, ranges, POSIX classes, properties, nested classes,
/// `\q{…}` string disjunctions, and — where the grammar allows it — set algebra.
fn Parser::klass(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let (view, sset, single_chars, negate) = self.read_class(rest)
  if sset.has_strings() {
    (view, StringClass(set=sset))
  } else {
    let set = sset.charset()
    let node = if self.full_folding() && !negate {
      class_with_folds(set, single_chars)
    } else {
      Class(set~)
    }
    (view, node)
  }
}

///|
fn Parser::read_class(
  self : Parser,
  rest : StringView,
) -> (StringView, @prop.StringSet, Array[Int32], Bool) raise Refused {
  if self.depth >= self.nest_limit {
    raise self.refuse(rest, "pattern nests too deeply")
  }
  self.depth += 1
  defer {
    self.depth -= 1
  }
  let mut view = rest.exact_view(start=1)
  let negate = view.length() > 0 && view.at(0).to_int() == '^'
  if negate {
    view = view.exact_view(start=1)
  }
  let first_is_literal = self.dialect is Python
  let operands : Array[ClassOperand] = []
  let ops : Array[String] = []
  let single_chars : Array[Int32] = []
  let mut cs = @prop.CharSet::empty()
  let mut settled = @prop.CharSet::empty()
  let mut sset = @prop.StringSet::empty()
  let mut first = true
  let mut has_item = false
  let v_mode = self.dialect is Ecma262 && self.flags.unicode_sets
  while true {
    if view.length() == 0 {
      raise self.refuse(view, "unterminated character set")
    }
    let c = view.at(0).to_int()
    if c == ']' && !(first && first_is_literal) {
      if v_mode && ops.length() > 0 && !has_item {
        raise self.refuse(view, "missing right-hand operand in character class")
      }
      view = view.exact_view(start=1)
      break
    }
    if v_mode {
      let is_op = c == '&' || c == '-'
      if is_op {
        if !has_item {
          raise self.refuse(view, "invalid character in character class")
        }
      } else if view.length() > 1 &&
        view.at(1).to_int() == c &&
        is_double_reserved(c) {
        raise self.refuse(view, "invalid character in character class")
      } else if c != '[' && is_reserved_in_class(c) {
        raise self.refuse(view, "invalid character in character class")
      }
    }
    first = false
    if self.set_ops() {
      match self.match_set_op(view, c) {
        Some(op) => {
          if v_mode && ops.length() > 0 && ops[0] != op {
            raise self.refuse(
              view, "cannot mix -- and && in the same character class",
            )
          }
          operands.push({ raw: cs, settled, strings: sset, })
          ops.push(op)
          cs = @prop.CharSet::empty()
          settled = @prop.CharSet::empty()
          sset = @prop.StringSet::empty()
          has_item = false
          view = view.exact_view(start=2)
          continue
        }
        None =>
          if v_mode && (c == '&' || c == '-') {
            raise self.refuse(view, "invalid character in character class")
          }
      }
    }
    let (next, part) = self.class_item(view)
    view = next
    has_item = true
    match part {
      Strings(set~) => {
        if v_mode &&
          view.length() > 0 &&
          view.at(0).to_int() == '-' &&
          !(view.length() > 1 && view.at(1).to_int() == '-') {
          raise self.refuse(view, "invalid character class")
        }
        sset = sset.union(set)
      }
      Many(set~) => {
        if self.dialect is Ecma262 &&
          (self.flags.unicode || self.flags.unicode_sets) &&
          view.length() > 0 &&
          view.at(0).to_int() == '-' {
          let after = if view.length() > 1 { view.at(1).to_int() } else { 0 }
          let dash = if self.flags.unicode_sets { '-' } else { ']' }
          if after != dash.to_int() {
            raise self.refuse(view, "invalid character class")
          }
        }
        cs = cs.union(set)
      }
      Fixed(set~) => settled = settled.union(set)
      One(code~) => {
        let lo = code
        if view.length() > 1 &&
          view.at(0).to_int() == '-' &&
          view.at(1).to_int() != ']' &&
          !(self.set_ops() && view.at(1).to_int() == '-') {
          let (next, hi) = self.class_item(view.exact_view(start=1))
          view = next
          match hi {
            One(code~) => {
              if lo > code {
                raise self.refuse(
                  view,
                  "bad character range \{lo.unsafe_to_char()}-\{code.unsafe_to_char()}",
                )
              }
              cs = cs.union(@prop.CharSet::of([(lo, code)]))
            }
            Many(set~) =>
              if self.dialect is Ecma262 &&
                !(self.flags.unicode || self.flags.unicode_sets) {
                cs = cs
                  .union(@prop.CharSet::single(lo))
                  .union(@prop.CharSet::single('-'.to_int()))
                  .union(set)
              } else {
                raise self.refuse(view, "bad character range")
              }
            Fixed(set~) =>
              if self.dialect is Ecma262 &&
                !(self.flags.unicode || self.flags.unicode_sets) {
                cs = cs
                  .union(@prop.CharSet::single(lo))
                  .union(@prop.CharSet::single('-'.to_int()))
                settled = settled.union(set)
              } else {
                raise self.refuse(view, "bad character range")
              }
            Strings(_) => raise self.refuse(view, "bad character range")
          }
        } else {
          cs = cs.union(@prop.CharSet::single(lo))
          single_chars.push(lo)
        }
      }
    }
  }
  operands.push({ raw: cs, settled, strings: sset, })
  let combined = self.combine_operands(operands, ops)
  if negate {
    if combined.has_strings() {
      raise self.refuse(rest, "cannot negate a class containing strings")
    }
    let comp = @prop.StringSet::from_charset(combined.charset().complement())
    (view, comp, single_chars, true)
  } else {
    (view, combined, single_chars, false)
  }
}

///|
fn Parser::match_set_op(self : Parser, view : StringView, c : Int32) -> String? {
  if view.length() <= 1 {
    return None
  }
  let c2 = view.at(1).to_int()
  if c == '-' && c2 == '-' {
    Some("--")
  } else if c == '&' && c2 == '&' {
    Some("&&")
  } else if c == '~' && self.version is V1 && c2 == '~' {
    Some("~~")
  } else if c == '|' && self.version is V1 && c2 == '|' {
    Some("||")
  } else {
    None
  }
}

///|
fn Parser::combine_operands(
  self : Parser,
  operands : Array[ClassOperand],
  ops : Array[String],
) -> @prop.StringSet {
  let mut acc = self.fold_operand(operands[0])
  for i = 1; i < operands.length(); i = i + 1 {
    let op = ops[i - 1]
    let next = self.fold_operand(operands[i])
    acc = if op == "--" {
      acc.difference(next)
    } else if op == "&&" {
      acc.intersection(next)
    } else if op == "~~" {
      let u = acc.union(next)
      u.difference(acc.intersection(next))
    } else {
      acc.union(next)
    }
  }
  acc
}

///|
fn Parser::fold_operand(
  self : Parser,
  operand : ClassOperand,
) -> @prop.StringSet {
  let raw = if self.flags.ignorecase {
    if self.bytes_mode && !self.flags.unicode {
      fold_ascii_charset(operand.raw)
    } else {
      operand.raw.fold()
    }
  } else {
    operand.raw
  }
  let base = @prop.StringSet::from_charset(raw.union(operand.settled))
  let strs = if self.flags.ignorecase && !operand.strings.is_empty() {
    operand.strings.fold()
  } else {
    operand.strings
  }
  if strs.is_empty() {
    base
  } else {
    base.union(strs)
  }
}

///|
fn fold_ascii_charset(set : @prop.CharSet) -> @prop.CharSet {
  let extra : Array[(Int32, Int32)] = []
  for code in 'a'.to_int()..<='z'.to_int() {
    if set.contains(code) {
      extra.push((code - 32, code - 32))
    }
    if set.contains(code - 32) {
      extra.push((code, code))
    }
  }
  @prop.CharSet::of(set.ranges() + extra)
}

///|
fn class_with_folds(set : @prop.CharSet, single_chars : Array[Int32]) -> Node {
  let alternatives : Array[Node] = [Class(set~)]
  let seen : Array[String] = []
  for code in single_chars {
    let folded = @prop.fold_code(code)
    if folded.length() < 2 || seen.contains(folded) {
      continue
    }
    seen.push(folded)
    alternatives.push(Fold(fold=folded))
  }
  if alternatives.length() == 1 {
    alternatives[0]
  } else {
    Alt(items=alternatives)
  }
}

///|
fn Parser::set_ops(self : Parser) -> Bool {
  match self.dialect {
    Python => self.version is V1
    Ecma262 => self.flags.unicode_sets
    Lexmatch => false
  }
}

///|
fn Parser::class_item(
  self : Parser,
  rest : StringView,
) -> (StringView, ClassPart) raise Refused {
  let c = rest.at(0).to_int()
  if c == '[' && rest.length() > 1 && rest.at(1).to_int() == ':' {
    match self.posix(rest) {
      Some((set, view)) => return (view, Many(set~))
      None => ()
    }
  }
  if c == '[' && self.set_ops() {
    let (view, nested, _, _) = self.read_class(rest)
    if nested.has_strings() {
      return (view, Strings(set=nested))
    } else {
      return (view, Fixed(set=nested.charset()))
    }
  }
  if c == '\\' {
    return self.class_escape(rest)
  }
  let (ch, view) = next_char(rest)
  (view, One(code=ch.to_int()))
}
