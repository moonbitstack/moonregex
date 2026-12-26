// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A parsed quantifier: `*`, `+`, `?`, `{n}`, `{n,}`, `{n,m}`, or a fuzzy
/// budget — with whether the `+` that followed it made it possessive.
priv struct Quant {
  min : Int32
  max : Int32?
  possessive : Bool
  fuzzy : FuzzySpec?
}

///|
/// An atom and the quantifier that may follow it.
fn Parser::term(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let (after_atom, atom, assertion) = self.atom(rest)
  let (rest, node) = self.quantify(atom, after_atom)
  if node is Repeat(node=Lookaround(..), ..) && !(self.dialect is Python) {
    raise self.refuse(after_atom, "nothing to repeat")
  }
  if node is Repeat(..) && assertion {
    raise self.refuse(after_atom, "nothing to repeat")
  }
  (rest, node)
}

///|
/// The quantifier after an atom, if there is one.
fn Parser::quantify(
  self : Parser,
  atom : Node,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let (rest, quant) = self.quantifier(rest)
  match quant {
    None => (rest, atom)
    Some(q) => {
      let (rest, reluctant, possessive_mod) = if rest.length() > 0 &&
        rest.at(0).to_int() == '?' {
        (rest.exact_view(start=1), true, false)
      } else if rest.length() > 0 && rest.at(0).to_int() == '+' {
        (rest.exact_view(start=1), false, true)
      } else {
        (rest, false, false)
      }
      let (_, again) = self.quantifier(rest)
      if again is Some(_) {
        raise self.refuse(rest, "multiple repeat")
      }
      let node = match q.fuzzy {
        Some(spec) => Fuzzy(spec~, node=atom)
        None => {
          let possessive = q.possessive || possessive_mod
          let repeated = Repeat(
            node=atom,
            min=q.min,
            max=q.max,
            greedy=!reluctant,
          )
          if possessive {
            Atomic(node=repeated)
          } else {
            repeated
          }
        }
      }
      (rest, node)
    }
  }
}

///|
/// Read a quantifier, or nothing.
fn Parser::quantifier(
  self : Parser,
  rest : StringView,
) -> (StringView, Quant?) raise Refused {
  if rest.length() == 0 {
    return (rest, None)
  }
  let c = rest.at(0).to_int()
  if c == '*' {
    return (
      rest.exact_view(start=1),
      Some({ min: 0, max: None, possessive: false, fuzzy: None, }),
    )
  }
  if c == '+' {
    return (
      rest.exact_view(start=1),
      Some({ min: 1, max: None, possessive: false, fuzzy: None, }),
    )
  }
  if c == '?' {
    return (
      rest.exact_view(start=1),
      Some({ min: 0, max: Some(1), possessive: false, fuzzy: None, }),
    )
  }
  if c != '{' {
    return (rest, None)
  }
  match self.read_until_close(rest.exact_view(start=1), '}') {
    None => {
      if self.strict_braces() {
        raise self.refuse(rest, "unterminated quantifier")
      }
      (rest, None)
    }
    Some((inner, after)) =>
      match self.counted(inner) {
        Some((min, max)) => {
          let (after, possessive) = if after.length() > 0 &&
            after.at(0).to_int() == '+' {
            (after.exact_view(start=1), true)
          } else {
            (after, false)
          }
          (after, Some({ min, max, possessive, fuzzy: None, }))
        }
        None =>
          match self.fuzzy_spec(inner) {
            Some(spec) =>
              (
                after,
                Some({
                  min: 0,
                  max: None,
                  possessive: false,
                  fuzzy: Some(spec),
                }),
              )
            None => {
              if self.strict_braces() {
                raise self.refuse(rest, "invalid quantifier")
              }
              (rest, None)
            }
          }
      }
  }
}

///|
/// Whether a stray `{` is a refusal or a literal.
fn Parser::strict_braces(self : Parser) -> Bool {
  match self.dialect {
    Ecma262 => self.flags.unicode || self.flags.unicode_sets
    Lexmatch => true
    Python => false
  }
}

///|
/// Read `{n}`, `{n,}`, `{n,m}` out of a quantifier body.
fn Parser::counted(
  self : Parser,
  body : StringView,
) -> (Int32, Int32?)? raise Refused {
  let mut i = 0
  let min = match self.digits(body, 0) {
    None => return None
    Some((n, next)) => {
      i = next
      n
    }
  }
  if i == body.length() {
    return Some((min, Some(min)))
  }
  if body.at(i).to_int() != ',' {
    return None
  }
  if i + 1 == body.length() {
    return Some((min, None))
  }
  let (max, next) = match self.digits(body, i + 1) {
    None => return None
    Some(pair) => pair
  }
  if next != body.length() {
    return None
  }
  if min > max {
    raise self.refuse(body, "min repeat greater than max repeat")
  }
  Some((min, Some(max)))
}

///|
/// Read a fuzzy budget out of a quantifier body: `{e<=1}`, `{i<=2,d<=1}`,
/// `{2i+1d+1s<=3}`, or `{i<=a,d<=b,s<=c,e<=k:w_i,w_d,w_s}`.
fn Parser::fuzzy_spec(_self : Parser, body : StringView) -> FuzzySpec? {
  let (main_part, weights_part) = match body.split_once(":") {
    Some((lhs, rhs)) => (lhs, Some(rhs))
    None => (body, None)
  }
  let mut spec : FuzzySpec = {
    insertions: None,
    deletions: None,
    substitutions: None,
    errors: None,
    cost: None,
    max_cost: None,
  }
  let mut seen = false
  for part in main_part.to_owned().split(",") {
    let (lhs, rhs) = match part[:].split_once("<=") {
      None => return None
      Some(pair) => pair
    }
    let budget = match parse_int(rhs.trim()) {
      None => return None
      Some(n) => n
    }
    let name = lhs.trim()
    if name.contains("+") ||
      (
        name.length() > 1 &&
        name.at(0).to_int() >= '0' &&
        name.at(0).to_int() <= '9'
      ) {
      match parse_weighted_terms(name) {
        None => return None
        Some((wi, wd, ws)) =>
          spec = { ..spec, cost: Some((wi, wd, ws)), max_cost: Some(budget), }
      }
    } else {
      match name.to_owned() {
        "e" => spec = { ..spec, errors: Some(budget), }
        "i" => spec = { ..spec, insertions: Some(budget), }
        "d" => spec = { ..spec, deletions: Some(budget), }
        "s" => spec = { ..spec, substitutions: Some(budget), }
        _ => return None
      }
    }
    seen = true
  }
  if !seen {
    return None
  }
  match weights_part {
    None => Some(spec)
    Some(wstr) => {
      let nums : Array[Int32] = []
      for piece in wstr.to_owned().split(",") {
        match parse_int(piece.trim()) {
          None => return None
          Some(v) => nums.push(v)
        }
      }
      if nums.length() != 3 {
        return None
      }
      let mc = match spec.max_cost {
        Some(v) => Some(v)
        None => spec.errors
      }
      Some({ ..spec, cost: Some((nums[0], nums[1], nums[2])), max_cost: mc, })
    }
  }
}

///|
fn parse_weighted_terms(name : StringView) -> (Int32, Int32, Int32)? {
  let mut wi = 0
  let mut wd = 0
  let mut ws = 0
  for term in name.to_owned().split("+") {
    let t = term.trim()
    if t.length() == 0 {
      return None
    }
    let letter = t.exact_view(start=t.length() - 1)
    let count = if t.length() == 1 {
      1
    } else {
      match parse_int(t.exact_view(end=t.length() - 1)) {
        None => return None
        Some(n) => n
      }
    }
    match letter.to_owned() {
      "i" => wi = count
      "d" => wd = count
      "s" => ws = count
      _ => return None
    }
  }
  Some((wi, wd, ws))
}
