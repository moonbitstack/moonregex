// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// The syntax tree as text: what `Pattern::dump` answers.
///
/// Not the pattern — a parse and re-print loses spacing and comments, and
/// folds flags into the nodes — but close enough to read a pattern back from,
/// which is what tests and debugging want.
pub fn Ast::dump(self : Ast) -> String {
  let buf = StringBuilder::StringBuilder()
  dump_node(self.root, buf)
  buf.to_string()
}

///|
fn dump_node(node : Node, buf : StringBuilder) -> Unit {
  match node {
    Empty => ()
    Char(code~) => dump_char(code, buf)
    Fold(fold~) => dump_fold(fold, buf)
    Any(dotall~) => buf.write_string(if dotall { "\\n" } else { "." })
    Class(set~) => dump_class(set, buf)
    StringClass(set~) => dump_string_class(set, buf)
    Seq(items~) =>
      for item in items {
        dump_node(item, buf)
      }
    Alt(items~) => {
      let mut first = true
      for item in items {
        if !first {
          buf.write_string("|")
        }
        first = false
        dump_node(item, buf)
      }
    }
    Repeat(node~, min~, max~, greedy~) => {
      dump_node(node, buf)
      dump_repeat_bounds(min, max, greedy, buf)
    }
    Group(slot~, node~) => {
      ignore(slot)
      buf.write_string("(")
      dump_node(node, buf)
      buf.write_string(")")
    }
    Atomic(node~) => {
      buf.write_string("(?>")
      dump_node(node, buf)
      buf.write_string(")")
    }
    Lookaround(node~, look~) => {
      buf.write_string(
        match look {
          Ahead(positive=true) => "(?="
          Ahead(positive=false) => "(?!"
          Behind(positive=true) => "(?<="
          Behind(positive=false) => "(?<!"
        },
      )
      dump_node(node, buf)
      buf.write_string(")")
    }
    Backref(slot~, ..) => buf.write_string("\\\{slot}")
    Cond(probe~, yes~, no~) => dump_cond(probe, yes, no, buf)
    Anchor(anchor~) => dump_anchor(anchor, buf)
    Keep => buf.write_string("\\K")
    Grapheme => buf.write_string("\\X")
    Fuzzy(spec~, node~) => {
      dump_node(node, buf)
      buf.write_string(dump_fuzzy(spec))
    }
    Define(node~) => {
      buf.write_string("(?(DEFINE)")
      dump_node(node, buf)
      buf.write_string(")")
    }
    Recurse(target~) =>
      match target {
        Whole => buf.write_string("(?R)")
        Group(slot~) => buf.write_string("(?\{slot})")
        Named(name~) => buf.write_string("(?&" + name + ")")
      }
    Verb(kind~) => dump_verb(kind, buf)
  }
}

///|
fn dump_repeat_bounds(
  min : Int32,
  max : Int32?,
  greedy : Bool,
  buf : StringBuilder,
) -> Unit {
  match max {
    None =>
      if min == 0 {
        buf.write_string("*")
      } else if min == 1 {
        buf.write_string("+")
      } else {
        buf.write_string("{\{min},}")
      }
    Some(m) =>
      if min == m {
        buf.write_string("{\{min}}")
      } else if min == 0 && m == 1 {
        buf.write_string("?")
      } else if min == 0 {
        buf.write_string("{\{m}}")
      } else {
        buf.write_string("{\{min},\{m}}")
      }
  }
  if !greedy {
    buf.write_string("?")
  }
}

///|
fn dump_cond(probe : Cond, yes : Node, no : Node?, buf : StringBuilder) -> Unit {
  buf.write_string("(?(")
  match probe {
    ByGroup(slot~) => buf.write_string("\{slot}")
    ByLook(..) => buf.write_string("?")
    ByRecurse(target~) =>
      buf.write_string(
        match target {
          AnyRecursion => "R"
          GroupRecursion(slot~) => "R\{slot}"
          NamedRecursion(name~) => "R&" + name
        },
      )
  }
  dump_node(yes, buf)
  match no {
    None => ()
    Some(n) => {
      buf.write_string("|")
      dump_node(n, buf)
    }
  }
  buf.write_string(")")
}

///|
fn dump_anchor(anchor : Anchor, buf : StringBuilder) -> Unit {
  buf.write_string(
    match anchor {
      StartLine(multiline=true) => "^"
      StartLine(multiline=false) => "\\A"
      EndLine(multiline=true, ..) => "$"
      EndLine(multiline=false, before_final_newline=true) => "$"
      EndLine(multiline=false, before_final_newline=false) => "\\Z"
      TextStart => "\\A"
      TextEnd => "\\Z"
      WordBoundary(negate=false, ..) => "\\b"
      WordBoundary(negate=true, ..) => "\\B"
      WordStart => "\\m"
      WordEnd => "\\M"
      SearchAnchor => "\\G"
    },
  )
}

///|
fn dump_verb(kind : VerbKind, buf : StringBuilder) -> Unit {
  buf.write_string(
    match kind {
      Accept => "(*ACCEPT)"
      Fail => "(*FAIL)"
      Commit => "(*COMMIT)"
      Mark(name~) => "(*MARK:" + name + ")"
      Prune(name~) => verb_arg("(*PRUNE", name)
      Skip(name~) => verb_arg("(*SKIP", name)
      Then(name~) => verb_arg("(*THEN", name)
      LimitMatch(n~) => "(*LIMIT_MATCH:\{n})"
      LimitRecursion(n~) => "(*LIMIT_RECURSION:\{n})"
      Version => "(*VERSION)"
      Fence => "(*FENCE)"
    },
  )
}

///|
fn verb_arg(verb : String, name : String?) -> String {
  match name {
    None => verb + ")"
    Some(n) => verb + ":" + n + ")"
  }
}

///|
fn dump_fuzzy(spec : FuzzySpec) -> String {
  let parts : Array[String] = []
  match spec.insertions {
    Some(n) => parts.push("i<=\{n}")
    None => ()
  }
  match spec.deletions {
    Some(n) => parts.push("d<=\{n}")
    None => ()
  }
  match spec.substitutions {
    Some(n) => parts.push("s<=\{n}")
    None => ()
  }
  match spec.errors {
    Some(n) => parts.push("e<=\{n}")
    None => ()
  }
  match (spec.cost, spec.max_cost) {
    (Some((wi, wd, ws)), Some(mc)) => parts.push("\{wi}i+\{wd}d+\{ws}s<=\{mc}")
    (Some((wi, wd, ws)), None) => parts.push("\{wi}i+\{wd}d+\{ws}s<=1")
    _ => ()
  }
  "{" + parts.join(",") + "}"
}

///|
fn hex_of(code : Int32) -> String {
  let table = "0123456789ABCDEF"
  let buf = StringBuilder::StringBuilder()
  let mut n = code
  if n == 0 {
    buf.write_char('0')
    return buf.to_string()
  }
  let digs : Array[Char] = []
  while n > 0 {
    digs.push(table[n % 16].to_int().unsafe_to_char())
    n = n / 16
  }
  let mut i = digs.length() - 1
  while i >= 0 {
    buf.write_char(digs[i])
    i -= 1
  }
  buf.to_string()
}

///|
fn dump_char(code : Int32, buf : StringBuilder) -> Unit {
  if code >= 0x20 && code < 0x7F {
    buf.write_char(code.unsafe_to_char())
  } else {
    buf.write_string("\\x")
    buf.write_string(hex_of(code))
  }
}

///|
fn dump_fold(fold : String, buf : StringBuilder) -> Unit {
  for c in fold {
    dump_char(c.to_int(), buf)
  }
}

///|
fn dump_class(set : @prop.CharSet, buf : StringBuilder) -> Unit {
  buf.write_string("[")
  for (lo, hi) in set.ranges() {
    if lo == hi {
      dump_char(lo, buf)
    } else {
      dump_char(lo, buf)
      buf.write_string("-")
      dump_char(hi, buf)
    }
  }
  buf.write_string("]")
}

///|
fn dump_string_class(set : @prop.StringSet, buf : StringBuilder) -> Unit {
  buf.write_string("[")
  for (lo, hi) in set.charset().ranges() {
    if lo == hi {
      dump_char(lo, buf)
    } else {
      dump_char(lo, buf)
      buf.write_string("-")
      dump_char(hi, buf)
    }
  }
  if set.strings.length() > 0 {
    buf.write_string("\\q{")
    for idx, seq in set.strings {
      if idx > 0 {
        buf.write_string("|")
      }
      for cp in seq {
        dump_char(cp, buf)
      }
    }
    buf.write_string("}")
  }
  if set.emoji_kinds.length() > 0 {
    buf.write_string("\\p{RGI_Emoji}")
  }
  buf.write_string("]")
}
