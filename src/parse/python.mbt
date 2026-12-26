// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Read a pattern into the syntax tree.
///
/// `flags` are the compile-time flags; the pattern's own global inline flags
/// are merged into them as they are met, and the merged result is what
/// `Ast::flags` answers.
pub fn parse(
  pattern : StringView,
  flags~ : Flags = flags,
  dialect~ : Dialect = dialect,
  lists? : Map[String, Array[String]],
  nest_limit~ : Int32 = MAX_DEPTH,
) -> Ast raise Refused {
  parse_core(pattern, flags, dialect, lists.unwrap_or({}), nest_limit, false)
}

///|
/// Read a binary byte pattern into the syntax tree, allowing `(?-u)` byte mode
/// and arbitrary `[\x00-\xFF]` byte classes.
pub fn parse_bytes(
  pattern : StringView,
  flags~ : Flags = Flags::new(ascii=true, unicode=false),
  lists? : Map[String, Array[String]],
  nest_limit~ : Int32 = MAX_DEPTH,
) -> Ast raise Refused {
  parse_core(pattern, flags, Python, lists.unwrap_or({}), nest_limit, true)
}

///|
fn parse_core(
  pattern : StringView,
  raw_flags : Flags,
  dialect : Dialect,
  lists : Map[String, Array[String]],
  nest_limit : Int32,
  bytes_mode : Bool,
) -> Ast raise Refused {
  if dialect is Ecma262 && raw_flags.unicode && raw_flags.unicode_sets {
    raise Pattern(
      msg="invalid regular expression flags",
      at=0,
      line=1,
      column=1,
    )
  }
  let eff_flags = if raw_flags.version is V1 && !raw_flags.fullcase {
    { ..raw_flags, fullcase: true, }
  } else {
    raw_flags
  }
  let parser : Parser = {
    src: pattern,
    rest: pattern,
    dialect,
    version: eff_flags.version,
    flags: eff_flags,
    groups: 0,
    groupindex: {},
    named_lists: {},
    lists,
    open: [],
    depth: 0,
    nest_limit: if nest_limit < 1 {
      1
    } else {
      nest_limit
    },
    bytes_mode,
  }
  parser.read()
}

///|
/// Read the whole pattern: global inline flags, one alternation, nothing left.
fn Parser::read(self : Parser) -> Ast raise Refused {
  let mut rest = self.rest
  if self.dialect is Python {
    while true {
      let next = self.global_flags(rest)
      if next.length() == rest.length() {
        break
      }
      rest = next
    }
  }
  let (rest, root) = self.alternation(rest)
  if rest.length() > 0 {
    let c = rest.at(0).to_int()
    let msg = if c == ')' {
      "unbalanced parenthesis"
    } else if c == ']' {
      "unbalanced bracket"
    } else {
      "unexpected character"
    }
    raise self.refuse(rest, msg)
  }
  {
    root,
    groups: self.groups,
    groupindex: self.groupindex,
    named_lists: self.named_lists,
    flags: self.flags,
  }
}

///|
/// `sequence ('|' sequence)*`
fn Parser::alternation(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let branches : Array[Node] = []
  let mut view = rest
  let (next, first) = self.sequence(view)
  view = next
  branches.push(first)
  while view.length() > 0 && view.at(0).to_int() == '|' {
    let (nxt, branch) = self.sequence(view.exact_view(start=1))
    branches.push(branch)
    view = nxt
  }
  (view, if branches.length() == 1 { branches[0] } else { Alt(items=branches) })
}

///|
/// `term*`, up to the end of the pattern, a `|`, or the `)` closing a group.
fn Parser::sequence(
  self : Parser,
  rest : StringView,
) -> (StringView, Node) raise Refused {
  let items : Array[Node] = []
  let mut view = self.skip_space(rest)
  while view.length() > 0 {
    let c = view.at(0).to_int()
    if c == '|' || c == ')' {
      break
    }
    let (next, item) = self.term(view)
    items.push(item)
    view = self.skip_space(next)
  }
  let items = merge_folds(items)
  (
    view,
    if items.length() == 0 {
      Empty
    } else if items.length() == 1 {
      items[0]
    } else {
      Seq(items~)
    },
  )
}

///|
/// One atom: a literal, a class, a group, an escape, an assertion.
fn Parser::atom(
  self : Parser,
  rest : StringView,
) -> (StringView, Node, Bool) raise Refused {
  if rest.length() == 0 {
    raise self.refuse(rest, "unexpected end of pattern")
  }
  let c = rest.at(0).to_int()
  if c == '(' {
    let (view, node) = self.group(rest)
    return (view, node, false)
  }
  if c == '[' {
    let (view, node) = self.klass(rest)
    return (view, node, false)
  }
  if c == '\\' {
    return self.escape(rest)
  }
  if c == '.' {
    let node = if self.dialect is Lexmatch {
      Any(dotall=true)
    } else {
      Any(dotall=self.flags.dotall)
    }
    return (rest.exact_view(start=1), node, false)
  }
  if c == '^' {
    return (
      rest.exact_view(start=1),
      Anchor(anchor=StartLine(multiline=self.flags.multiline)),
      true,
    )
  }
  if c == '$' {
    return (
      rest.exact_view(start=1),
      Anchor(
        anchor=EndLine(
          multiline=self.flags.multiline,
          before_final_newline=self.dialect is Python,
        ),
      ),
      true,
    )
  }
  if c == '?' || c == '*' || c == '+' {
    raise self.refuse(rest, "nothing to repeat")
  }
  if c == '{' {
    match self.read_until_close(rest.exact_view(start=1), '}') {
      Some((inner, _)) =>
        match self.counted(inner) {
          Some(_) => raise self.refuse(rest, "nothing to repeat")
          None =>
            if self.strict_braces() {
              raise self.refuse(rest, "lone quantifier brackets")
            }
        }
      None =>
        if self.strict_braces() {
          raise self.refuse(rest, "lone quantifier brackets")
        }
    }
  }
  if c == '}' && self.strict_braces() {
    raise self.refuse(rest, "lone quantifier brackets")
  }
  let (ch, view) = next_char(rest)
  (view, self.literal(ch.to_int()), false)
}
