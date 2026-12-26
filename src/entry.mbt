// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Compile `pattern` into a `Pattern`.
///
/// `flags` and `dialect` set the grammar; `lists` feeds `\L<name>` named lists;
/// `partial` turns on partial matching. A pattern the grammar refuses is refused
/// here, with where reading stopped.
///
/// `config` and `policy` configure engine routing (`Auto`, `LinearOnly`,
/// `Backtrack`) and resource limits via `@moonknob.Merge`, rejecting patterns
/// that require backtracking under `EnginePolicy::LinearOnly`.
#callsite(autofill(loc))
pub fn compile(
  pattern : StringView,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
  policy? : EnginePolicy,
  loc~ : SourceLoc,
) -> Pattern raise @parse.Refused {
  let eff = resolve_config(config~, policy?, loc~)
  let ast = @parse.parse(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    nest_limit=eff.limits.nest_limit,
  )
  let program = @exec.compile(ast, nfa_states_limit=eff.limits.nfa_states_limit)
  if eff.policy is LinearOnly && !program.is_linear() {
    let reason = program
      .nonlinear_reason()
      .unwrap_or("NFA state limit exceeded")
    raise @parse.Refused::unsupported_linear(reason, loc~)
  }
  Pattern::{
    pat: pattern.to_owned(),
    flags: ast.flags(),
    dialect,
    ast,
    program,
    partial,
    config: eff,
  }
}

///|
/// Scan `text` for the leftmost match, as Python's `re.search`.
pub fn search(
  pattern : StringView,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> Match? raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).search(text, pos~, endpos~, limit~)
}

///|
/// Match only at `pos` (Python's `re.match`): fail unless the pattern matches
/// where the scan begins, not somewhere later in the text.
pub fn prefix(
  pattern : StringView,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  pos~ : Int32 = 0,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> Match? raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).prefix(text, pos~, limit~)
}

///|
/// Match the whole region `pos..endpos` (Python's `re.fullmatch`).
pub fn full(
  pattern : StringView,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> Match? raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).full(text, pos~, endpos~, limit~)
}

///|
/// All non-overlapping matches, as Python's `re.findall`.
///
/// With no group named and the pattern holding one or none, the matches (or the
/// single group) are returned. With two or more groups and no `group` given, the
/// call is ambiguous and refused — pass `group` to say which to collect, or use
/// `finditer` to walk `Match` objects that carry them all.
pub fn findall(
  pattern : StringView,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  group~ : Group = Whole,
  overlapped~ : Bool = false,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> Array[String?] raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).findall(text, group~, overlapped~, pos~, endpos~, limit~)
}

///|
/// Lazily yield every match as a `Match` object without upfront full-scan
/// allocation, as Python's `re.finditer`.
pub fn finditer(
  pattern : StringView,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  overlapped~ : Bool = false,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> Iter[Match] raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).finditer(text, pos~, endpos~, overlapped~, limit~)
}

///|
/// Split `text` on the pattern, as Python's `re.split`.
pub fn split(
  pattern : StringView,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  maxsplit~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> Array[String?] raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).split(text, maxsplit~, pos~, endpos~, limit~)
}

///|
/// Lazily split `text` on the pattern, yielding slices and captured separator
/// groups on demand, as `regex.splititer`.
pub fn splititer(
  pattern : StringView,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  maxsplit~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> Iter[String?] raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).splititer(text, maxsplit~, pos~, endpos~, limit~)
}

///|
/// Replace matches with `repl`, as Python's `re.sub`.
pub fn sub(
  pattern : StringView,
  repl : String,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> String raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).sub(text, repl, count~, pos~, endpos~, limit~)
}

///|
/// Replace matches with `repl`, returning the new text and how many matches
/// were replaced, as Python's `re.subn`.
pub fn subn(
  pattern : StringView,
  repl : String,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> (String, Int32) raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).subn(text, repl, count~, pos~, endpos~, limit~)
}

///|
/// Replace matches with `repl`, as `regex.subf` — `repl` is a format template
/// whose fields name groups (`{}`, `{0}`, `{name}`, `{0[0]}`).
pub fn subf(
  pattern : StringView,
  repl : String,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> String raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).subf(text, repl, count~, pos~, endpos~, limit~)
}

///|
/// Replace matches with `repl`, returning the new text and the count, as
/// `regex.subfn`.
pub fn subfn(
  pattern : StringView,
  repl : String,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> (String, Int32) raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).subfn(text, repl, count~, pos~, endpos~, limit~)
}

///|
/// Replace matches with the result of `f(match)`, as Python's `re.sub` with a
/// callable replacement.
pub fn sub_with(
  pattern : StringView,
  f : (Match) -> String raise @parse.Refused,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> String raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).subn_with(text, f, count~, pos~, endpos~, limit~).0
}

///|
/// Replace matches with `f(match)`, returning the new text and the count, as
/// Python's `re.subn` with a callable replacement.
pub fn subn_with(
  pattern : StringView,
  f : (Match) -> String raise @parse.Refused,
  text : String,
  flags~ : @parse.Flags = @parse.flags,
  dialect~ : @parse.Dialect = @parse.Python,
  count~ : Int32 = 0,
  pos~ : Int32 = 0,
  endpos~ : Int32 = -1,
  limit~ : Int32 = 10000000,
  lists? : Map[String, Array[String]],
  partial~ : Bool = false,
  config~ : RegexConfig = config,
) -> (String, Int32) raise @parse.Refused {
  compile(
    pattern,
    flags~,
    dialect~,
    lists=lists.unwrap_or(Map([])),
    partial~,
    config~,
  ).subn_with(text, f, count~, pos~, endpos~, limit~)
}
