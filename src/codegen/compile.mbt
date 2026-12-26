// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Errors raised during `#regex.compile` attribute inspection and static code
/// generation.
pub(all) suberror CodegenError {
  InvalidAttribute(
    file~ : String,
    line~ : Int32,
    column~ : Int32,
    msg~ : String,
  )
  InvalidPattern(
    file~ : String,
    line~ : Int32,
    column~ : Int32,
    pattern~ : String,
    detail~ : String,
  )
  NonLinearPattern(
    file~ : String,
    line~ : Int32,
    column~ : Int32,
    pattern~ : String,
    feature~ : String,
  )
  QuoteFailed(msg~ : String)
}

///|
/// Validated `#regex.compile(...)` specification extracted from one MoonBit
/// declaration.
pub struct CompiledSpec {
  decl_name : String
  fn_prefix : String
  pattern : String
  dialect : @parse.Dialect
  flags : @parse.Flags
  linear_required : Bool
  file : String
  line : Int32
  column : Int32
  static_dfa : @exec.StaticDfa?
}

///|
/// `@gen.Generator` implementation for `#regex.compile(...)` declarations.
pub struct RegexGenerator {
  max_dfa_states : Int32
}

///|
/// Create a `RegexGenerator` with an upper bound on materialized static DFA
/// states per compiled pattern.
pub fn RegexGenerator::new(max_dfa_states~ : Int32 = 128) -> RegexGenerator {
  { max_dfa_states, }
}

///|
fn regex_attr_spec() -> @attr.Spec {
  @attr.Spec::new("regex.compile")
  .required("pattern", @attr.Str)
  .optional("dialect", @attr.Str)
  .optional("flags", @attr.Str)
  .optional("linear", @attr.Bool)
  .optional("name", @attr.Str)
}

///|
fn parse_dialect_name(
  name : String?,
  file : String,
  line : Int32,
  column : Int32,
) -> @parse.Dialect raise CodegenError {
  match name {
    None | Some("python") => @parse.Python
    Some("ecma262") | Some("ecma") => @parse.Ecma262
    Some("lexmatch") => @parse.Lexmatch
    Some(other) =>
      raise InvalidAttribute(
        file~,
        line~,
        column~,
        msg="unknown regex dialect '\{other}'",
      )
  }
}

///|
fn parse_flags_str(
  spec : String?,
  file : String,
  line : Int32,
  column : Int32,
) -> @parse.Flags raise CodegenError {
  match spec {
    None | Some("") => @parse.flags
    Some(s) => {
      let mut ignorecase = false
      let mut multiline = false
      let mut dotall = false
      let mut verbose = false
      let mut ascii = false
      let mut unicode = true
      let mut unicode_sets = false
      for ch in s {
        match ch {
          'i' => ignorecase = true
          'm' => multiline = true
          's' => dotall = true
          'x' => verbose = true
          'a' => {
            ascii = true
            unicode = false
          }
          'u' => {
            unicode = true
            ascii = false
          }
          'v' => {
            unicode_sets = true
            unicode = false
          }
          _ =>
            raise InvalidAttribute(
              file~,
              line~,
              column~,
              msg="unknown regex flag '\{ch}'",
            )
        }
      }
      @parse.Flags::new(
        ignorecase~,
        multiline~,
        dotall~,
        verbose~,
        ascii~,
        unicode~,
        unicode_sets~,
      )
    }
  }
}

///|
fn inspect_decls(
  decls : Array[@gen.Decl],
  max_dfa_states : Int32,
) -> Array[CompiledSpec] raise CodegenError {
  let spec_def = regex_attr_spec()
  let out : Array[CompiledSpec] = []
  for decl in decls {
    let attrs = decl.attrs()
    let found = @attr.all(attrs, "regex.compile")
    for a in found {
      let file = decl.file()
      let args = spec_def.bind(a, file~) catch {
        e =>
          raise InvalidAttribute(
            file~,
            line=decl.span().line,
            column=decl.span().column,
            msg=e.to_string(),
          )
      }
      let pattern = args.str("pattern").unwrap()
      let dialect = parse_dialect_name(
        args.str("dialect"),
        file,
        args.line,
        args.column,
      )
      let flags = parse_flags_str(
        args.str("flags"),
        file,
        args.line,
        args.column,
      )
      let linear_required = args.bool("linear").unwrap_or(false)
      let fn_prefix = args.str("name").unwrap_or(decl.name())
      let ast = @parse.parse(pattern, flags~, dialect~) catch {
        e =>
          raise InvalidPattern(
            file~,
            line=args.line,
            column=args.column,
            pattern~,
            detail=e.to_string(),
          )
      }
      let prog = @exec.compile(ast)
      if linear_required && !prog.is_linear() {
        let feature = prog
          .nonlinear_reason()
          .unwrap_or("nfa state budget exceeded")
        raise NonLinearPattern(
          file~,
          line=args.line,
          column=args.column,
          pattern~,
          feature~,
        )
      }
      let static_dfa = match prog.linear_nfa() {
        Some(nfa) => @exec.export_static_dfa(nfa, max_states=max_dfa_states)
        None => None
      }
      out.push({
        decl_name: decl.name(),
        fn_prefix,
        pattern,
        dialect,
        flags,
        linear_required,
        file,
        line: args.line,
        column: args.column,
        static_dfa,
      })
    }
  }
  out
}

///|
/// Parse and validate all `#regex.compile(...)` attributes in a MoonBit source
/// file without emitting code.
pub fn check_source(
  file : String,
  source : String,
  max_dfa_states~ : Int32 = 128,
) -> Array[CompiledSpec] raise CodegenError {
  let decls = @gen.read(file, source) catch {
    e => raise InvalidAttribute(file~, line=1, column=1, msg=e.to_string())
  }
  inspect_decls(decls, max_dfa_states)
}

///|
fn array_code(items : Array[String]) -> @quote.Code raise CodegenError {
  let buf = StringBuilder::StringBuilder()
  buf.write_char('[')
  for i, s in items {
    if i > 0 {
      buf.write_string(", ")
    }
    buf.write_string(s)
  }
  buf.write_char(']')
  @quote.expr(buf.to_string()).render() catch {
    e => raise QuoteFailed(msg=e.to_string())
  }
}

///|
fn dialect_expr(d : @parse.Dialect) -> String {
  match d {
    @parse.Python => "@moonregex.python"
    @parse.Ecma262 => "@moonregex.ecma262"
    @parse.Lexmatch => "@moonregex.lexmatch_dialect"
  }
}

///|
fn emit_spec(spec : CompiledSpec) -> @quote.Code raise CodegenError {
  let pat_fn = @quote.ident(spec.fn_prefix + "_pattern") catch {
    e => raise QuoteFailed(msg=e.to_string())
  }
  let match_fn = @quote.ident(spec.fn_prefix + "_is_match") catch {
    e => raise QuoteFailed(msg=e.to_string())
  }
  let pat_lit = @quote.string(spec.pattern)
  let d_code = @quote.expr(dialect_expr(spec.dialect)).render() catch {
    e => raise QuoteFailed(msg=e.to_string())
  }
  match spec.static_dfa {
    Some(dfa) => {
      let cls_id = @quote.ident(spec.fn_prefix + "_dfa_class") catch {
        e => raise QuoteFailed(msg=e.to_string())
      }
      let tr_id = @quote.ident(spec.fn_prefix + "_dfa_trans") catch {
        e => raise QuoteFailed(msg=e.to_string())
      }
      let acc_id = @quote.ident(spec.fn_prefix + "_dfa_accept") catch {
        e => raise QuoteFailed(msg=e.to_string())
      }
      let tpl =
        #|///|
        #|let $cls : Array[Int32] = $cls_val
        #|
        #|///|
        #|let $tr : Array[Int32] = $tr_val
        #|
        #|///|
        #|let $acc : Array[Bool] = $acc_val
        #|
        #|///|
        #|pub fn $match_fn(text : StringView) -> Bool {
        #|  let mut state : Int32 = $start
        #|  if $acc[state] {
        #|    return true
        #|  }
        #|  for ch in text {
        #|    let cp = ch.to_int()
        #|    let c = if cp >= 0 && cp < 128 { $cls[cp] } else { $non_ascii }
        #|    state = $tr[state * $stride + c]
        #|    if state < 0 {
        #|      return false
        #|    }
        #|    if $acc[state] {
        #|      return true
        #|    }
        #|  }
        #|  false
        #|}
        #|
        #|///|
        #|pub fn $pat_fn() -> @moonregex.Pattern raise @moonregex.Refused {
        #|  @moonregex.compile($pat_lit, dialect=$dialect)
        #|}
      @quote.items(tpl)
      .set("cls", cls_id)
      .set("cls_val", array_code(dfa.ascii_class.map(x => x.to_string())))
      .set("tr", tr_id)
      .set("tr_val", array_code(dfa.trans.map(x => x.to_string())))
      .set("acc", acc_id)
      .set(
        "acc_val",
        array_code(dfa.accept.map(x => if x { "true" } else { "false" })),
      )
      .set("match_fn", match_fn)
      .set("start", @quote.int(dfa.start_state))
      .set("non_ascii", @quote.int(dfa.non_ascii_class))
      .set("stride", @quote.int(dfa.num_classes))
      .set("pat_fn", pat_fn)
      .set("pat_lit", pat_lit)
      .set("dialect", d_code)
      .render() catch {
        e => raise QuoteFailed(msg=e.to_string())
      }
    }
    None => {
      let tpl =
        #|///|
        #|pub fn $pat_fn() -> @moonregex.Pattern raise @moonregex.Refused {
        #|  @moonregex.compile($pat_lit, dialect=$dialect)
        #|}
        #|
        #|///|
        #|pub fn $match_fn(text : StringView) -> Bool raise @moonregex.Refused {
        #|  $pat_fn().search(text.to_owned()) is Some(_)
        #|}
      @quote.items(tpl)
      .set("pat_fn", pat_fn)
      .set("match_fn", match_fn)
      .set("pat_lit", pat_lit)
      .set("dialect", d_code)
      .render() catch {
        e => raise QuoteFailed(msg=e.to_string())
      }
    }
  }
}

///|
pub impl @gen.Generator for RegexGenerator with fn name(_self) {
  "moonregex"
}

///|
pub impl @gen.Generator for RegexGenerator with fn generate(self, decls) {
  let specs = inspect_decls(decls, self.max_dfa_states)
  let blocks : Array[@quote.Code] = []
  for spec in specs {
    blocks.push(emit_spec(spec))
  }
  @quote.join(blocks)
}

///|
/// Validate `#regex.compile(...)` attributes in `source` and render a complete
/// MoonBit `.g.mbt` file via `@gen.render`.
pub fn generate_source(
  file : String,
  source : String,
  max_dfa_states~ : Int32 = 128,
) -> String raise {
  let g = RegexGenerator::new(max_dfa_states~)
  @gen.render(g, [(file, source)])
}
