// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Coarse error classification aligned with the stack's ternary error algebra
/// (`Refused` for invalid patterns or contract violations, `Exceeded` for
/// resource/step/state ceilings, `Broken` for internal faults).
#derive(Eq, Compare, Hash, Debug)
pub(all) enum ErrorClass {
  Refused
  Exceeded
  Broken
}

///|
pub impl Show for ErrorClass with fn output(self, logger) {
  logger.write_string(
    match self {
      Refused => "Refused"
      Exceeded => "Exceeded"
      Broken => "Broken"
    },
  )
}

///|
/// Why a pattern, or a run of one, was refused.
///
/// The word is deliberate: a pattern is input, and this library is fed
/// patterns it did not write. Refusals say what was wrong and where; the
/// step ceiling says how far the run got before giving up.
#derive(Eq, Debug)
pub(all) suberror Refused {
  /// The pattern is not the grammar it claims: `at` is the code point offset
  /// reading stopped at, `line` and `column` are where that is in the text.
  Pattern(msg~ : String, at~ : Int32, line~ : Int32, column~ : Int32)
  /// The run passed `limit` steps and stopped; `got` is how far it got.
  Exceeded(limit~ : Int32, got~ : Int32)
  /// A call needed one group out of a pattern that has several, and none was
  /// named — `findall` with two groups or more, for instance.
  Ambiguous(groups~ : Int32)
  /// The pattern uses a construct that requires backtracking (such as a
  /// backreference, recursion, lookaround, or fuzzy quantifier) while compiled
  /// under `EnginePolicy::LinearOnly`.
  UnsupportedLinear(feature~ : String, loc~ : String)
}

///|
pub extend Refused with Eq::{equal, not_equal}

///|
pub extend Refused with Debug::{to_repr}

///|
pub extend Refused with Show::{output, to_string}

///|
pub impl Show for Refused with fn output(self, logger) {
  logger.write_string(
    match self {
      Pattern(msg~, at~, line~, column~) =>
        "\{msg} at position \{at} (line \{line}, column \{column})"
      Exceeded(limit~, got~) => "match exceeded \{limit} steps (got \{got})"
      Ambiguous(groups~) =>
        "pattern has \{groups} groups; pass group= to say which one to take"
      UnsupportedLinear(feature~, loc~) =>
        "pattern requires backtracking (\{feature}), disallowed under LinearOnly at \{loc}"
    },
  )
}

///|
/// Classify a `Refused` error into the ternary `ErrorClass` algebra.
pub fn Refused::error_class(self : Refused) -> ErrorClass {
  match self {
    Exceeded(..) => ErrorClass::Exceeded
    Pattern(..) | Ambiguous(..) | UnsupportedLinear(..) => ErrorClass::Refused
  }
}

///|
/// Build an `UnsupportedLinear` error capturing the caller's source location.
#callsite(autofill(loc))
pub fn Refused::unsupported_linear(
  feature : String,
  loc~ : SourceLoc,
) -> Refused {
  UnsupportedLinear(feature~, loc=loc.to_string())
}

///|
/// Build a structured `Pattern` syntax error with offset, line, and column.
pub fn Refused::pattern(
  msg : String,
  at~ : Int32 = 0,
  line~ : Int32 = 1,
  column~ : Int32 = 1,
) -> Refused {
  Pattern(msg~, at~, line~, column~)
}

///|
/// Refuse the pattern, saying where reading stopped in code-point offsets.
fn Parser::refuse(self : Parser, rest : StringView, msg : String) -> Refused {
  let at = code_point_offset(self.src, rest.start_offset())
  let (line, column) = line_column(self.src, rest.start_offset())
  Pattern(msg~, at~, line~, column~)
}

///|
fn code_point_offset(src : StringView, offset : Int32) -> Int32 {
  let mut count = 0
  let mut i = 0
  for c in src {
    if i >= offset {
      break
    }
    count += 1
    i += if c.to_int() >= 0x10000 { 2 } else { 1 }
  }
  count
}

///|
fn line_column(src : StringView, offset : Int32) -> (Int32, Int32) {
  let mut line = 1
  let mut column = 1
  let mut i = 0
  for c in src {
    if i >= offset {
      break
    }
    if c == '\n' {
      line += 1
      column = 1
    } else {
      column += 1
    }
    i += if c.to_int() >= 0x10000 { 2 } else { 1 }
  }
  (line, column)
}
