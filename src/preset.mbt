// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// The preset flags, for callers who want to tweak one and keep the rest.
pub let flags : @parse.Flags = @parse.flags

///|
/// The preset dialect: Python's `re`.
pub let dialect : @parse.Dialect = @parse.dialect

///|
/// The flags type, re-exported so a caller needs only this package.
pub type Flags = @parse.Flags

///|
pub type Dialect = @parse.Dialect

///|
pub type Version = @parse.Version

///|
/// The Python `re` dialect — the default, and the one most callers want.
pub let python : Dialect = @parse.Python

///|
/// The ECMA-262 `RegExp` dialect — JSON Schema and OpenAPI "string" patterns.
pub let ecma262 : Dialect = @parse.Ecma262

///|
/// The MoonBit `lexmatch` dialect — `@string.Regex` and the lexer.
pub let lexmatch_dialect : Dialect = @parse.Lexmatch

///|
/// The error the grammar and engine raise when a pattern cannot be read or a
/// group the pattern does not have is asked for.
pub type Refused = @parse.Refused

///|
/// Coarse error classification (`Refused` / `Exceeded` / `Broken`), re-exported
/// so a caller needs only this package.
pub type ErrorClass = @parse.ErrorClass

// ---------------------------------------------------------------------------
// Flag constants & module aliases (Python `re` / `regex` surface)
// ---------------------------------------------------------------------------

///|
/// Short alias for `ignorecase` (`re.I`).
pub let i : Flags = @parse.Flags::new(ignorecase=true)

///|
/// `ignorecase` — Python's `re.IGNORECASE`.
pub let ignorecase : Flags = i

///|
/// Short alias for `multiline` (`re.M`).
pub let m : Flags = @parse.Flags::new(multiline=true)

///|
/// `multiline` — Python's `re.MULTILINE`.
pub let multiline : Flags = m

///|
/// Short alias for `dotall` (`re.S`).
pub let s : Flags = @parse.Flags::new(dotall=true)

///|
/// `dotall` — Python's `re.DOTALL`.
pub let dotall : Flags = s

///|
/// Short alias for `verbose` (`re.X`).
pub let x : Flags = @parse.Flags::new(verbose=true)

///|
/// `verbose` — Python's `re.VERBOSE`.
pub let verbose : Flags = x

///|
/// Short alias for `ascii` (`re.A`).
pub let a : Flags = @parse.Flags::new(ascii=true)

///|
/// `ascii` — Python's `re.ASCII`.
pub let ascii : Flags = a

///|
/// Short alias for `unicode` (`re.U`).
pub let u : Flags = @parse.Flags::new(unicode=true)

///|
/// `unicode` — Python's `re.UNICODE`.
pub let unicode : Flags = u

///|
/// Short alias for `fullcase` (`regex.F`).
pub let f : Flags = @parse.Flags::new(fullcase=true)

///|
/// `fullcase` — Python's `re.FULLCASE`.
pub let fullcase : Flags = f

///|
/// Short alias for `word` (`regex.W`).
pub let w : Flags = @parse.Flags::new(word=true)

///|
/// `word` — `regex.WORD`.
pub let word : Flags = w

///|
/// Short alias for `bestmatch` (`regex.B`).
pub let b : Flags = @parse.Flags::new(bestmatch=true)

///|
/// `bestmatch` — `regex.BESTMATCH`.
pub let bestmatch : Flags = b

///|
/// Short alias for `enhancematch` (`regex.E`).
pub let e : Flags = @parse.Flags::new(enhancematch=true)

///|
/// `enhancematch` — `regex.ENHANCEMATCH`.
pub let enhancematch : Flags = e

///|
/// Short alias for `reverse` (`regex.R`).
pub let r : Flags = @parse.Flags::new(reverse=true)

///|
/// `reverse` — `regex.REVERSE`.
pub let reverse : Flags = r

///|
/// Short alias for `posix` (`regex.P`).
pub let p : Flags = @parse.Flags::new(posix=true)

///|
/// `posix` — `regex.POSIX`.
pub let posix : Flags = p

///|
/// Short alias for `version0` (`regex.V0`).
pub let v0 : Flags = @parse.Flags::new(version=@parse.V0)

///|
/// `version0` — `regex.VERSION0`.
pub let version0 : Flags = v0

///|
/// Short alias for `version1` (`regex.V1`).
pub let v1 : Flags = @parse.Flags::new(version=@parse.V1)

///|
/// `version1` — `regex.VERSION1`.
pub let version1 : Flags = v1

///|
/// The `V0` behaviour set, as a `Version` value — `regex.VERSION0`'s target.
pub let version0_value : @parse.Version = @parse.V0

///|
/// The `V1` behaviour set, as a `Version` value — `regex.VERSION1`'s target.
pub let version1_value : @parse.Version = @parse.V1

///|
/// The version the engine reads a Python pattern under when none is asked for.
pub let default_version : @parse.Version = @parse.V0

///|
/// The library version, as `regex.__version__` reports it.
pub let version : String = "0.4.0"

///|
/// The library version split into `(major, minor, patch)`, as
/// `regex.__version_info__` reports it.
pub let version_info : (Int32, Int32, Int32) = (0, 4, 0)
