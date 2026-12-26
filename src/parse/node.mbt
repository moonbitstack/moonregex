// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Which way a lookaround looks, and whether it wants to find something.
#derive(Eq, Debug)
pub enum Look {
  /// `(?=…)` / `(?!…)`
  Ahead(positive~ : Bool)
  /// `(?<=…)` / `(?<!…)`
  Behind(positive~ : Bool)
}

///|
pub extend Look with Eq::{equal, not_equal}

///|
pub extend Look with Debug::{to_repr}

///|
/// An assertion: something true of a position rather than of the text in it.
///
/// Every dialect difference about anchors is settled here at parse time —
/// `^` under `m` is a different node from `^` without it, and Python's `$`
/// (which also matches before a trailing newline) from ECMA-262's (which does
/// not) — so the executor reads one meaning per node.
#derive(Eq, Debug)
pub enum Anchor {
  /// `^`: start of line when `multiline`, of the text otherwise.
  StartLine(multiline~ : Bool)
  /// `$`: end of line when `multiline`, of the text otherwise.
  /// `before_final_newline` is Python's `$`, which also sits before a newline
  /// at the very end; ECMA-262's does not.
  EndLine(multiline~ : Bool, before_final_newline~ : Bool)
  /// `\A`: the start of the text, whatever the flags say.
  TextStart
  /// `\Z`, `\z`: the end of the text, whatever the flags say.
  TextEnd
  /// `\b`, `\B`: a word boundary, over the ASCII or the Unicode word set.
  WordBoundary(negate~ : Bool, ascii~ : Bool)
  /// `\m`, `\M`: the mrab-regex variants, at the start and the end of a word.
  WordStart
  WordEnd
  /// `\G`: where the search started, so a scan cannot drift.
  SearchAnchor
}

///|
pub extend Anchor with Eq::{equal, not_equal}

///|
pub extend Anchor with Debug::{to_repr}

///|
/// What a conditional tests.
#derive(Eq, Debug)
pub enum Cond {
  /// `(?(1)yes|no)`: whether a group took part in the match.
  ByGroup(slot~ : Int32)
  /// `(?(?=…)yes|no)`: whether a lookaround holds here.
  ByLook(node~ : Node, look~ : Look)
  /// `(?(R)…)`, `(?(R1)…)`, `(?(R&name)…)`: whether we are inside a recursion.
  ByRecurse(target~ : RecurseCond)
}

///|
pub extend Cond with Eq::{equal, not_equal}

///|
pub extend Cond with Debug::{to_repr}

///|
/// How much fuzz a fuzzy quantifier allows.
///
/// mrab-regex writes these as `{e<=1}`, `{i<=2,d<=1}`, `{2i+1d+1s<=3}`, or
/// `{i<=a,d<=b,s<=c,e<=k:w_i,w_d,w_s}`: a budget over insertions, deletions
/// and substitutions, either counted or weighed. The representation is settled
/// here before any of it executes, so the executor grows one interpreter for
/// fuzzy nodes rather than a fuzzy branch in every path.
#derive(Eq, Debug)
pub struct FuzzySpec {
  /// `i<=n`: how many insertions.
  insertions : Int32?
  /// `d<=n`: how many deletions.
  deletions : Int32?
  /// `s<=n`: how many substitutions.
  substitutions : Int32?
  /// `e<=n`: how many errors of any kind, when not broken down.
  errors : Int32?
  /// Weighted edit costs `(w_i, w_d, w_s)` when weighted matching is asked for.
  cost : (Int32, Int32, Int32)?
  /// Maximum total weighted cost ceiling when `cost` is present.
  max_cost : Int32?
}

///|
pub extend FuzzySpec with Eq::{equal, not_equal}

///|
pub extend FuzzySpec with Debug::{to_repr}

///|
/// What a recursion calls back into.
#derive(Eq, Debug)
pub enum Recurse {
  /// `(?R)`: the whole pattern.
  Whole
  /// `(?1)`: a capture group by number.
  Group(slot~ : Int32)
  /// `(?&name)`: a capture group by name.
  Named(name~ : String)
}

///|
pub extend Recurse with Eq::{equal, not_equal}

///|
pub extend Recurse with Debug::{to_repr}

///|
/// A control verb from the `regex` superset: `(*ACCEPT)`, `(*FAIL)`, and the
/// rest. `Accept` ends the whole match at the current position; `Fail` forces
/// the current match attempt to fail; `Mark` records a name; `Prune` and `Skip`
/// carry the position past a failure so the scan does not retry it.
#derive(Eq, Debug)
pub enum VerbKind {
  /// `(*ACCEPT)`: end the match successfully here.
  Accept
  /// `(*FAIL)` / `(*F)`: make this match attempt fail.
  Fail
  /// `(*COMMIT)`: fail the entire match, no further search.
  Commit
  /// `(*MARK:name)` / `(*:name)`: record a name on the match.
  Mark(name~ : String)
  /// `(*PRUNE)` / `(*PRUNE:name)`: fail and do not backtrack before this point.
  Prune(name~ : String?)
  /// `(*SKIP)` / `(*SKIP:name)`: fail and resume the scan after the mark.
  Skip(name~ : String?)
  /// `(*THEN)` / `(*THEN:name)`: fail and jump to the next alternative.
  Then(name~ : String?)
  /// `(*LIMIT_MATCH:n)`: set the match step ceiling.
  LimitMatch(n~ : Int32)
  /// `(*LIMIT_RECURSION:n)`: set the recursion depth ceiling.
  LimitRecursion(n~ : Int32)
  /// `(*VERSION)`: accept the current engine version (a no-op).
  Version
  /// `(*FENCE)`: prevent any backtracking past this point.
  Fence
}

///|
pub extend VerbKind with Eq::{equal, not_equal}

///|
pub extend VerbKind with Debug::{to_repr}

///|
/// The target of a recursion condition `(?(R)…)`.
#derive(Eq, Debug)
pub enum RecurseCond {
  /// `(?(R))`: inside any recursion.
  AnyRecursion
  /// `(?(R1))`: inside a recursion of group `slot`.
  GroupRecursion(slot~ : Int32)
  /// `(?(R&name))`: inside a recursion of named group `name`.
  NamedRecursion(name~ : String)
}

///|
pub extend RecurseCond with Eq::{equal, not_equal}

///|
pub extend RecurseCond with Debug::{to_repr}

///|
/// One node of the syntax tree every dialect is lowered into.
///
/// The tree is resolved: flags have been folded into the nodes that care
/// (`(?s:.)` is an `Any` that eats newlines, `(?i)k` is a class holding both
/// cases), so the executor never asks which grammar a node came from.
#derive(Eq, Debug)
pub enum Node {
  /// Matches the empty string.
  Empty
  /// One literal code point.
  Char(code~ : Int32)
  /// A literal run matched by full case folding: what it folds to, which may
  /// be longer or shorter than the run itself. `ß` folds to `ss`, so this node
  /// matches `SS` and `ss`, and a run of `s` and `s` matches `ß`. A run is one
  /// node rather than one per character because the comparison is over the
  /// folded text: `s` alone does not match `ß`.
  Fold(fold~ : String)
  /// `.`: any character, newlines included when `dotall`.
  Any(dotall~ : Bool)
  /// A character class, negation and folding already applied.
  Class(set~ : @prop.CharSet)
  /// A multi-codepoint string class from ECMA-262 `v` (`unicodeSets`), such as
  /// `\q{abc|def}` or `[\p{RGI_Emoji}--\p{Basic_Emoji}]`.
  StringClass(set~ : @prop.StringSet)
  /// Things one after another.
  Seq(items~ : Array[Node])
  /// Things one instead of another.
  Alt(items~ : Array[Node])
  /// `node` repeated `min` to `max` times (`None` for no ceiling), greedily
  /// or not.
  Repeat(node~ : Node, min~ : Int32, max~ : Int32?, greedy~ : Bool)
  /// A capture group; slot 0 is the whole match, 1 up are the parenthesised
  /// ones in the order their parentheses open.
  Group(slot~ : Int32, node~ : Node)
  /// `(?>…)`: once through, no backtracking into it.
  Atomic(node~ : Node)
  /// A lookaround.
  Lookaround(node~ : Node, look~ : Look)
  /// A backreference to what a group captured, case-folded when `icase`.
  Backref(slot~ : Int32, icase~ : Bool, fullcase~ : Bool)
  /// A conditional: test, then one branch or the other.
  Cond(probe~ : Cond, yes~ : Node, no~ : Node?)
  /// An assertion.
  Anchor(anchor~ : Anchor)
  /// `\K`: everything before here stops counting towards the match.
  Keep
  /// `\X`: one grapheme cluster.
  Grapheme
  /// The enclosed node, matched with a budget of edits.
  Fuzzy(spec~ : FuzzySpec, node~ : Node)
  /// `(?(DEFINE)…)`: declare subroutines, match empty. The body's groups are
  /// registered (and compiled into sub-programs) but never matched inline.
  Define(node~ : Node)
  /// A recursive call back into the pattern.
  Recurse(target~ : Recurse)
  /// A control verb: `(*ACCEPT)`, `(*FAIL)`, `(*MARK:name)`, `(*PRUNE)`,
  /// `(*SKIP)`.
  Verb(kind~ : VerbKind)
}

///|
pub extend Node with Eq::{equal, not_equal}

///|
pub extend Node with Debug::{to_repr}
