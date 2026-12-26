// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// What an anchor tests at the current position.
pub(all) enum AnchorKind {
  TextStart
  TextEnd
  LineStart
  LineEnd
  /// End of the text, or just before a single trailing newline — Python's `$`
  /// and `\Z`.
  SoftEnd
  WordBoundary(negate~ : Bool, ascii~ : Bool)
  WordStart
  WordEnd
  /// `\G`: where the search started.
  SearchStart
}

///|
/// The target of a `(*LIMIT_MATCH:n)` / `(*LIMIT_RECURSION:n)` verb.
pub(all) enum LimitKind {
  Match
  Recursion
}

///|
/// What a recursion condition `(?(R)…)` tests.
pub(all) enum RecurseCondKind {
  /// `(?(R))`: inside any recursion.
  AnyRecursion
  /// `(?(R1))`: inside a recursion of group `slot`.
  GroupRecursion(slot~ : Int32)
  /// `(?(R&name))`: inside a recursion of named group `name`.
  NamedRecursion(name~ : String)
}

///|
/// Execution engine routing policy.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum EngineMode {
  Auto
  LinearOnly
  Backtrack
}

///|
/// One instruction of the flat program the tree is lowered into.
///
/// Every jump and slot is an `Int`, the native index type of `Array`; only the
/// literal code point in `Char` is `Int32`, because that is the type the parse
/// tree and the property tables speak.
pub(all) enum Inst {
  Char(code~ : Int32)
  /// A literal run compared by full case folding: the folded text, as code
  /// points.
  Fold(codes~ : Array[Int32])
  Any(except_newline~ : Bool)
  Class(set~ : @prop.CharSet)
  /// A multi-codepoint string class from ECMA-262 `v` (`unicodeSets`).
  StringClass(set~ : @prop.StringSet)
  Anchor(kind~ : AnchorKind)
  /// Greedy choice: try `x` first, then `y`.
  Split(x~ : Int32, y~ : Int32)
  /// Reluctant choice: try `y` first, then `x`.
  SplitLazy(x~ : Int32, y~ : Int32)
  Jmp(x~ : Int32)
  Save(slot~ : Int32)
  Match
  /// A backreference to the text a group captured.
  Backref(slot~ : Int32, icase~ : Bool, fullcase~ : Bool)
  /// `\K`: the match starts here, not where the search did.
  Keep
  /// `\X`: one grapheme cluster.
  Grapheme
  /// An atomic group: match the sub-program, commit, no backing into it.
  Atomic(id~ : Int32)
  /// A lookahead: run the sub-program at the position, do not consume.
  Lookahead(id~ : Int32, positive~ : Bool)
  /// A lookbehind: run the sub-program ending at the position, do not consume.
  Lookbehind(id~ : Int32, positive~ : Bool)
  /// A conditional on whether a group took part.
  CondGroup(slot~ : Int32, yes_id~ : Int32, no_id~ : Int32)
  /// A conditional on whether a lookaround holds.
  CondLook(id~ : Int32, yes_id~ : Int32, no_id~ : Int32)
  /// Unbounded repetition of a sub-program.
  Star(body_id~ : Int32, greedy~ : Bool)
  /// Recurse into a named group's sub-program.
  RecurseGroup(slot~ : Int32)
  /// Recurse into the whole pattern.
  RecurseWhole
  /// A fuzzy match over a literal/character-class sequence.
  FuzzyLit(
    target~ : Array[@prop.CharSet],
    ins~ : Int32,
    del~ : Int32,
    sub~ : Int32,
    err~ : Int32,
    w_ins~ : Int32,
    w_del~ : Int32,
    w_sub~ : Int32,
    max_cost~ : Int32,
  )
  /// A fuzzy match over an arbitrary nested sub-expression NFA.
  FuzzySub(
    nfa_id~ : Int32,
    ins~ : Int32,
    del~ : Int32,
    sub~ : Int32,
    err~ : Int32,
    w_ins~ : Int32,
    w_del~ : Int32,
    w_sub~ : Int32,
    max_cost~ : Int32,
  )
  /// `(*ACCEPT)`: end the whole match here, successfully.
  Accept
  /// `(*FAIL)` / `(*F)`: make this match attempt fail at this position.
  Fail
  /// `(*COMMIT)`: fail the entire match, no further search.
  Commit
  /// `(*PRUNE)`: fail the current branch and stop backtracking this start.
  Prune
  /// `(*SKIP)` / `(*SKIP:name)`: fail and resume the search at the mark.
  Skip(name~ : String?)
  /// `(*THEN)` / `(*THEN:name)`: fail and jump to the next alternative.
  Then
  /// `(*MARK:name)`: record a mark at the current position.
  Mark(name~ : String)
  /// `(*LIMIT_MATCH:n)` / `(*LIMIT_RECURSION:n)`: set a ceiling.
  Limit(kind~ : LimitKind, n~ : Int32)
  /// `(*VERSION)`: accept the current engine version — a no-op.
  Version
  /// `(*FENCE)`: prevent any backtracking past this point.
  Fence
  /// `(?(R)…)`: a conditional on whether we are inside a recursion.
  CondRecurse(cond~ : RecurseCondKind, yes_id~ : Int32, no_id~ : Int32)
}

///|
/// A compiled pattern: the flat program, the sub-programs for groups and other
/// constructs, and how many capture groups it has (group 0 not counted).
///
/// Also caches the linear Thompson NFA, literal prefilter, and lazy DFA
/// metadata for linear-time execution.
pub struct Program {
  code : Array[Inst]
  ngroups : Int32
  group_codes : Map[Int32, Array[Inst]]
  extra : Map[Int32, Array[Inst]]
  groupindex : Map[String, Array[Int32]]
  priv flags : @parse.Flags
  priv nfa : LinearNfa?
  priv rev_nfa : LinearNfa?
  priv classes : CharClasses?
  priv prefilter : Prefilter
  priv nonlinear : String?
  priv dfa_ok : Bool
  priv fuzzy_nfas : Map[Int32, LinearNfa]
}

///|
/// The outcome of a run: where the whole match sits, every group's last span,
/// full repeated-capture history, fuzzy edit details, marks, and partial flag.
pub struct MatchResult {
  /// Code point offset where the whole match begins.
  start : Int32
  /// Code point offset just past where the whole match ends.
  end : Int32
  /// One span per group, group 0 first; `(-1, -1)` means the group did not
  /// take part.
  spans : Array[(Int32, Int32)]
  /// Full chronological capture history per group, group 0 first.
  captures_history : Array[Array[(Int32, Int32)]]
  /// The edit budget spent, when the pattern was fuzzy, as
  /// `(substitutions, insertions, deletions)`; `None` otherwise.
  fuzzy : (Int32, Int32, Int32)?
  /// The individual edits, when the pattern was fuzzy, as
  /// `(substitutions, insertions, deletions)` — each a list of
  /// `(string_offset, pattern_offset)`; `None` otherwise.
  fuzzy_changes : (
    Array[(Int32, Int32)],
    Array[(Int32, Int32)],
    Array[(Int32, Int32)],
  )?
  /// The marks `(*MARK:name)` set during the match, in the order they were set.
  marks : Array[String]
  /// Whether the match is partial: the pattern ran out of text and would have
  /// gone on had the subject continued.
  partial : Bool
}

///|
/// Whether the compiled pattern can execute strictly in linear $O(n \cdot m)$
/// time via Thompson NFA / PikeVM / Lazy Hybrid DFA.
pub fn Program::is_linear(self : Program) -> Bool {
  self.nonlinear is None && self.nfa is Some(_)
}

///|
/// Why the pattern cannot execute on the linear engine, or `None` when linear.
pub fn Program::nonlinear_reason(self : Program) -> String? {
  self.nonlinear
}

///|
/// Expose the compiled linear NFA when linear-eligible.
pub fn Program::linear_nfa(self : Program) -> LinearNfa? {
  self.nfa
}

///|
/// Expose the extracted literal prefilter.
pub fn Program::prefilter(self : Program) -> Prefilter {
  self.prefilter
}

///|
/// Inspect an AST node for constructs that require backtracking.
pub fn find_nonlinear(node : @parse.Node) -> String? {
  match node {
    @parse.Empty
    | @parse.Char(_)
    | @parse.Fold(_)
    | @parse.Any(_)
    | @parse.Class(_)
    | @parse.StringClass(_)
    | @parse.Anchor(_)
    | @parse.Keep
    | @parse.Grapheme => None
    @parse.Seq(items~) | @parse.Alt(items~) => {
      for item in items {
        match find_nonlinear(item) {
          Some(r) => return Some(r)
          None => ()
        }
      }
      None
    }
    @parse.Repeat(node=inner, ..) | @parse.Group(node=inner, ..) =>
      find_nonlinear(inner)
    @parse.Backref(..) => Some("backreference")
    @parse.Lookaround(..) => Some("lookaround")
    @parse.Atomic(..) => Some("atomic group or possessive quantifier")
    @parse.Cond(..) => Some("conditional")
    @parse.Recurse(..) => Some("recursion")
    @parse.Define(..) => Some("subroutine definition")
    @parse.Fuzzy(..) => Some("fuzzy quantifier")
    @parse.Verb(..) => Some("control verb")
  }
}

///|
/// Whether `node` contains only constructs eligible for Lazy Hybrid DFA
/// execution (no anchors, multi-codepoint folds, string classes, or graphemes).
pub fn can_use_dfa(node : @parse.Node) -> Bool {
  match node {
    @parse.Empty | @parse.Char(_) | @parse.Any(_) | @parse.Class(_) => true
    @parse.Seq(items~) | @parse.Alt(items~) => {
      for item in items {
        if !can_use_dfa(item) {
          return false
        }
      }
      true
    }
    @parse.Repeat(node=inner, ..) | @parse.Group(node=inner, ..) =>
      can_use_dfa(inner)
    _ => false
  }
}
