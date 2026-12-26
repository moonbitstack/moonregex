// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Escape `pattern` so the result matches it literally, under `dialect`.
///
/// The three grammars do not agree on what needs escaping, so the same string
/// comes back spelled three ways:
///
/// - `Python` — Python's `re.escape`: the characters that can mean something to
///   the grammar are backslashed, everything else is left alone. With
///   `special_only` off every non-alphanumeric is escaped; `literal_spaces`
///   stops spaces from being escaped.
/// - `Ecma262` — `RegExp.escape` of ECMA-262: punctuation that is not a syntax
///   character becomes `\x..`, syntax characters are backslashed, and a
///   leading alphanumeric is spelled `\x..` too so the result can never read
///   as a quantifier's neighbour.
/// - `Lexmatch` — the `@string.Regex` grammar: its metacharacters are
///   backslashed and control characters are spelled in the escapes that
///   grammar knows (`\n`, `\t`, `\u{..}`), never `\x..`.
pub fn escape(
  pattern : StringView,
  dialect~ : @parse.Dialect = @parse.Python,
  special_only~ : Bool = true,
  literal_spaces~ : Bool = false,
) -> String {
  match dialect {
    @parse.Python => escape_python(pattern, special_only, literal_spaces)
    @parse.Ecma262 => escape_ecma(pattern)
    @parse.Lexmatch => escape_lexmatch(pattern, special_only)
  }
}

///|
fn escape_python(
  pattern : StringView,
  special_only : Bool,
  literal_spaces : Bool,
) -> String {
  let buf = StringBuilder::StringBuilder()
  for c in pattern {
    let code = c.to_int()
    let is_alnum = is_ascii_alnum(code)
    let is_space = code == 0x20 ||
      code == 0x09 ||
      code == 0x0A ||
      code == 0x0D ||
      code == 0x0B ||
      code == 0x0C
    if is_alnum {
      buf.write_char(c)
    } else if literal_spaces && is_space {
      buf.write_char(c)
    } else if special_only && !is_python_special(c) {
      buf.write_char(c)
    } else {
      buf.write_char('\\')
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
fn escape_ecma(pattern : StringView) -> String {
  let buf = StringBuilder::StringBuilder()
  let chars : Array[Char] = []
  for c in pattern {
    chars.push(c)
  }
  for i = 0; i < chars.length(); i = i + 1 {
    let code = chars[i].to_int()
    if i == 0 && is_ascii_alnum(code) {
      buf.write_string(hex_escape(code, 2))
    } else {
      buf.write_string(encode_for_regexp_escape(code))
    }
  }
  buf.to_string()
}

///|
fn encode_for_regexp_escape(code : Int32) -> String {
  match code {
    0x09 => "\\t"
    0x0A => "\\n"
    0x0B => "\\v"
    0x0C => "\\f"
    0x0D => "\\r"
    _ =>
      if is_ecma_syntax_char(code) {
        "\\" + code.unsafe_to_char().to_string()
      } else if is_ecma_other_punctuator(code) || code == 0x20 {
        hex_escape(code, 2)
      } else if code >= 0xD800 && code <= 0xDFFF {
        "\\u" + hex_digits(code, 4)
      } else {
        code.unsafe_to_char().to_string()
      }
  }
}

///|
fn is_ecma_syntax_char(code : Int32) -> Bool {
  match code {
    0x5E
    | 0x24
    | 0x5C
    | 0x2E
    | 0x2A
    | 0x2B
    | 0x3F
    | 0x28
    | 0x29
    | 0x5B
    | 0x5D
    | 0x7B
    | 0x7D
    | 0x7C
    | 0x2F => true
    _ => false
  }
}

///|
fn is_ecma_other_punctuator(code : Int32) -> Bool {
  match code {
    0x2C
    | 0x2D
    | 0x3D
    | 0x3C
    | 0x3E
    | 0x23
    | 0x26
    | 0x21
    | 0x25
    | 0x3A
    | 0x3B
    | 0x40
    | 0x7E
    | 0x27
    | 0x60
    | 0x22 => true
    _ => false
  }
}

///|
fn escape_lexmatch(pattern : StringView, special_only : Bool) -> String {
  let buf = StringBuilder::StringBuilder()
  for c in pattern {
    let code = c.to_int()
    if code == 0x09 {
      buf.write_string("\\t")
    } else if code == 0x0A {
      buf.write_string("\\n")
    } else if code == 0x0B {
      buf.write_string("\\v")
    } else if code == 0x0C {
      buf.write_string("\\f")
    } else if code == 0x0D {
      buf.write_string("\\r")
    } else if is_lexmatch_special(code) {
      buf.write_char('\\')
      buf.write_char(c)
    } else if special_only || is_ascii_alnum(code) {
      buf.write_char(c)
    } else if code < 0x20 || code == 0x7F {
      buf.write_string("\\u{" + hex_digits(code, 0) + "}")
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
fn is_lexmatch_special(code : Int32) -> Bool {
  match code {
    0x5C
    | 0x2E
    | 0x2A
    | 0x2B
    | 0x3F
    | 0x28
    | 0x29
    | 0x5B
    | 0x5D
    | 0x7B
    | 0x7D
    | 0x7C
    | 0x5E
    | 0x24
    | 0x2D => true
    _ => false
  }
}

///|
fn is_ascii_alnum(code : Int32) -> Bool {
  (code >= 0x61 && code <= 0x7A) ||
  (code >= 0x41 && code <= 0x5A) ||
  (code >= 0x30 && code <= 0x39)
}

///|
fn hex_escape(code : Int32, width : Int32) -> String {
  "\\x" + hex_digits(code, width)
}

///|
fn hex_digits(value : Int32, width : Int32) -> String {
  let digits = "0123456789ABCDEF"
  let out : Array[Char] = []
  let mut n = value
  if n == 0 {
    out.push('0')
  }
  while n > 0 {
    out.push(digits[n % 16].to_int().unsafe_to_char())
    n = n / 16
  }
  while out.length() < width {
    out.push('0')
  }
  let buf = StringBuilder::StringBuilder()
  let mut i = out.length() - 1
  while i >= 0 {
    buf.write_char(out[i])
    i -= 1
  }
  buf.to_string()
}

///|
fn is_python_special(c : Char) -> Bool {
  c == '(' ||
  c == ')' ||
  c == '[' ||
  c == ']' ||
  c == '{' ||
  c == '}' ||
  c == '?' ||
  c == '*' ||
  c == '+' ||
  c == '-' ||
  c == '|' ||
  c == '^' ||
  c == '$' ||
  c == '\\' ||
  c == '.' ||
  c == '&' ||
  c == '~' ||
  c == '#' ||
  c == ' ' ||
  c == '\t' ||
  c == '\n' ||
  c == '\r' ||
  c == '\u{0B}' ||
  c == '\u{0C}'
}
