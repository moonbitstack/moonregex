// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Parse `pattern` as an ECMA-262 `RegExp` — the grammar JSON Schema and
/// OpenAPI mean by a "string" pattern, and what a browser hands `new RegExp`.
///
/// The tree is the same one Python's `re` reads into; only the dialect differs,
/// so the executor never asks which grammar a node came from.
pub fn ecma_parse(pattern : StringView) -> Ast raise Refused {
  parse(pattern, dialect=Ecma262)
}

///|
/// Parse an ECMA-262 `RegExp` with the flags already chosen by the caller.
pub fn ecma_parse_with(
  pattern : StringView,
  flags : Flags,
) -> Ast raise Refused {
  parse(pattern, flags~, dialect=Ecma262)
}

///|
/// The punctuators ECMA-262 reserves as a pair inside a class expression.
fn is_double_reserved(c : Int32) -> Bool {
  match c {
    0x26
    | 0x21
    | 0x23
    | 0x24
    | 0x25
    | 0x2A
    | 0x2B
    | 0x2C
    | 0x2E
    | 0x3A
    | 0x3B
    | 0x3C
    | 0x3D
    | 0x3E
    | 0x3F
    | 0x40
    | 0x5E
    | 0x60
    | 0x7E => true
    _ => false
  }
}

///|
/// The punctuation ECMA-262's `v` mode reserves inside a class expression, so
/// that a bare one cannot be mistaken for syntax.
fn is_reserved_in_class(c : Int32) -> Bool {
  match c {
    0x28
    | 0x29
    | 0x7B
    | 0x7D
    | 0x2F
    | 0x7C
    | 0x21
    | 0x23
    | 0x25
    | 0x2C
    | 0x3A
    | 0x3B
    | 0x3C
    | 0x3D
    | 0x3E
    | 0x40
    | 0x60
    | 0x7E
    | 0x26
    | 0x2D => true
    _ => false
  }
}
