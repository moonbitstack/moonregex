// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct Compile {
  counter : Array[Int32]
  extra : Map[Int32, Array[Inst]]
  group_codes : Map[Int32, Array[Inst]]
  groupindex : Map[String, Array[Int32]]
  fuzzy_nfas : Map[Int32, LinearNfa]
}

///|
fn Compile::new(groupindex : Map[String, Array[Int32]]) -> Compile {
  {
    counter: [0],
    extra: Map([]),
    group_codes: Map([]),
    groupindex,
    fuzzy_nfas: Map([]),
  }
}

///|
fn Compile::extra_for(self : Compile, node : @parse.Node) -> Int32 {
  let sub : Array[Inst] = []
  self.emit(node, sub)
  let id = self.counter[0]
  self.counter[0] = id + 1
  self.extra.set(id, sub)
  id
}

///|
fn Compile::emit(
  self : Compile,
  node : @parse.Node,
  code : Array[Inst],
) -> Unit {
  match node {
    @parse.Empty => ()
    @parse.Char(code=c) => code.push(Char(code=c))
    @parse.Fold(fold~) => code.push(Fold(codes=to_code_points(fold)))
    @parse.Any(dotall~) => code.push(Any(except_newline=!dotall))
    @parse.Class(set~) => code.push(Class(set~))
    @parse.StringClass(set~) => code.push(StringClass(set~))
    @parse.Seq(items~) =>
      for item in items {
        self.emit(item, code)
      }
    @parse.Alt(items~) => self.emit_alt(items, code)
    @parse.Repeat(node~, min~, max~, greedy~) =>
      self.emit_repeat(node, min, max, greedy, code)
    @parse.Group(slot~, node~) => {
      if !self.group_codes.contains(slot) {
        let wrapped : Array[Inst] = [Save(slot=2 * slot)]
        self.emit(node, wrapped)
        wrapped.push(Save(slot=2 * slot + 1))
        self.group_codes.set(slot, wrapped)
      }
      code.push(Save(slot=2 * slot))
      self.emit(node, code)
      code.push(Save(slot=2 * slot + 1))
    }
    @parse.Atomic(node~) => code.push(Atomic(id=self.extra_for(node)))
    @parse.Lookaround(node~, look~) => {
      let id = self.extra_for(node)
      match look {
        @parse.Ahead(positive~) => code.push(Lookahead(id~, positive~))
        @parse.Behind(positive~) => code.push(Lookbehind(id~, positive~))
      }
    }
    @parse.Backref(slot~, icase~, fullcase~) =>
      code.push(Backref(slot~, icase~, fullcase~))
    @parse.Cond(probe~, yes~, no~) => self.emit_cond(probe, yes, no, code)
    @parse.Anchor(anchor~) => code.push(Anchor(kind=anchor_to_kind(anchor)))
    @parse.Keep => code.push(Keep)
    @parse.Grapheme => code.push(Grapheme)
    @parse.Fuzzy(spec~, node~) => self.emit_fuzzy(spec, node, code)
    @parse.Define(node~) => {
      let scratch : Array[Inst] = []
      self.emit(node, scratch)
    }
    @parse.Recurse(target~) =>
      match target {
        @parse.Whole => code.push(RecurseWhole)
        @parse.Group(slot~) => code.push(RecurseGroup(slot~))
        @parse.Named(name~) => {
          let slot = match self.groupindex.get(name) {
            Some(slots) => slots[0]
            None => 0
          }
          code.push(RecurseGroup(slot~))
        }
      }
    @parse.Verb(kind~) => code.push(verb_to_inst(kind))
  }
}

///|
fn Compile::emit_cond(
  self : Compile,
  probe : @parse.Cond,
  yes : @parse.Node,
  no : @parse.Node?,
  code : Array[Inst],
) -> Unit {
  let yes_id = self.extra_for(yes)
  let no_sub : Array[Inst] = []
  match no {
    None => ()
    Some(n) => self.emit(n, no_sub)
  }
  let no_id = self.counter[0]
  self.counter[0] = no_id + 1
  self.extra.set(no_id, no_sub)
  match probe {
    @parse.ByGroup(slot~) => code.push(CondGroup(slot~, yes_id~, no_id~))
    @parse.ByLook(node~, look~) => {
      let body_id = self.extra_for(node)
      let look_inst = match look {
        @parse.Ahead(positive~) => Lookahead(id=body_id, positive~)
        @parse.Behind(positive~) => Lookbehind(id=body_id, positive~)
      }
      let look_id = self.counter[0]
      self.counter[0] = look_id + 1
      self.extra.set(look_id, [look_inst])
      code.push(CondLook(id=look_id, yes_id~, no_id~))
    }
    @parse.ByRecurse(target~) =>
      code.push(CondRecurse(cond=recurse_cond_kind(target), yes_id~, no_id~))
  }
}

///|
fn Compile::emit_fuzzy(
  self : Compile,
  spec : @parse.FuzzySpec,
  node : @parse.Node,
  code : Array[Inst],
) -> Unit {
  match fuzzy_params(spec) {
    None => self.emit(node, code)
    Some((ins, del, sub, err, wi, wd, ws, max_cost)) =>
      match flatten_literal(node) {
        Some(target) =>
          code.push(
            FuzzyLit(
              target~,
              ins~,
              del~,
              sub~,
              err~,
              w_ins=wi,
              w_del=wd,
              w_sub=ws,
              max_cost~,
            ),
          )
        None => {
          let sub_ast = @parse.Ast::built(
            node,
            groups=0,
            groupindex=Map([]),
            flags=@parse.flags,
          )
          match compile_nfa(sub_ast, pattern_id=0, max_states=4096) {
            Some(nfa) => {
              let id = self.counter[0]
              self.counter[0] = id + 1
              self.fuzzy_nfas.set(id, nfa)
              code.push(
                FuzzySub(
                  nfa_id=id,
                  ins~,
                  del~,
                  sub~,
                  err~,
                  w_ins=wi,
                  w_del=wd,
                  w_sub=ws,
                  max_cost~,
                ),
              )
            }
            None => self.emit(node, code)
          }
        }
      }
  }
}

///|
fn verb_to_inst(kind : @parse.VerbKind) -> Inst {
  match kind {
    @parse.Accept => Accept
    @parse.Fail => Fail
    @parse.Commit => Commit
    @parse.Prune(..) => Prune
    @parse.Skip(name~) => Skip(name~)
    @parse.Then(..) => Then
    @parse.Mark(name~) => Mark(name~)
    @parse.LimitMatch(n~) => Limit(kind=Match, n~)
    @parse.LimitRecursion(n~) => Limit(kind=Recursion, n~)
    @parse.Version => Version
    @parse.Fence => Fence
  }
}

///|
fn recurse_cond_kind(target : @parse.RecurseCond) -> RecurseCondKind {
  match target {
    @parse.AnyRecursion => AnyRecursion
    @parse.GroupRecursion(slot~) => GroupRecursion(slot~)
    @parse.NamedRecursion(name~) => NamedRecursion(name~)
  }
}

///|
fn Compile::emit_alt(
  self : Compile,
  items : ArrayView[@parse.Node],
  code : Array[Inst],
) -> Unit {
  let n = items.length()
  if n == 0 {
    return
  }
  if n == 1 {
    self.emit(items[0], code)
    return
  }
  let split_pc = code.length()
  code.push(Split(x=0, y=0))
  let b1 = code.length()
  self.emit(items[0], code)
  let jmp_pc = code.length()
  code.push(Jmp(x=0))
  self.emit_alt(items[1:], code)
  let end = code.length()
  code[split_pc] = Split(x=b1, y=jmp_pc + 1)
  code[jmp_pc] = Jmp(x=end)
}

///|
fn Compile::emit_repeat(
  self : Compile,
  node : @parse.Node,
  min : Int32,
  max : Int32?,
  greedy : Bool,
  code : Array[Inst],
) -> Unit {
  for _ in 0..<min {
    self.emit(node, code)
  }
  match max {
    None =>
      if !node_is_nullable(node) {
        let split_pc = code.length()
        code.push(if greedy { Split(x=0, y=0) } else { SplitLazy(x=0, y=0) })
        let body_pc = code.length()
        self.emit(node, code)
        code.push(Jmp(x=split_pc))
        let after = code.length()
        code[split_pc] = if greedy {
          Split(x=body_pc, y=after)
        } else {
          SplitLazy(x=body_pc, y=after)
        }
      } else {
        let body : Array[Inst] = []
        self.emit(node, body)
        let id = self.counter[0]
        self.counter[0] = id + 1
        self.extra.set(id, body)
        code.push(Star(body_id=id, greedy~))
      }
    Some(m) => {
      let more = m - min
      if more > 0 {
        self.emit_opt(more, node, greedy, code)
      }
    }
  }
}

///|
fn Compile::emit_opt(
  self : Compile,
  more : Int32,
  node : @parse.Node,
  greedy : Bool,
  code : Array[Inst],
) -> Unit {
  if more == 0 {
    return
  }
  let split_pc = code.length()
  code.push(if greedy { Split(x=0, y=0) } else { SplitLazy(x=0, y=0) })
  let a = code.length()
  self.emit(node, code)
  self.emit_opt(more - 1, node, greedy, code)
  let after = code.length()
  code[split_pc] = if greedy {
    Split(x=a, y=after)
  } else {
    SplitLazy(x=a, y=after)
  }
}

///|
fn anchor_to_kind(anchor : @parse.Anchor) -> AnchorKind {
  match anchor {
    @parse.StartLine(multiline~) =>
      if multiline {
        LineStart
      } else {
        TextStart
      }
    @parse.EndLine(multiline~, before_final_newline~) =>
      if multiline {
        LineEnd
      } else if before_final_newline {
        SoftEnd
      } else {
        TextEnd
      }
    @parse.TextStart => TextStart
    @parse.TextEnd => TextEnd
    @parse.WordBoundary(negate~, ascii~) => WordBoundary(negate~, ascii~)
    @parse.WordStart => WordStart
    @parse.WordEnd => WordEnd
    @parse.SearchAnchor => SearchStart
  }
}

///|
/// Compile a parsed pattern into the unified dual-engine `Program`.
pub fn compile(ast : @parse.Ast, nfa_states_limit~ : Int32 = 100000) -> Program {
  let state = Compile::new(ast.groupindex())
  let code : Array[Inst] = [Save(slot=0)]
  state.emit(ast.root(), code)
  code.push(Save(slot=1))
  code.push(Match)
  let nonlinear = find_nonlinear(ast.root())
  let nfa = match nonlinear {
    None => compile_nfa(ast, pattern_id=0, max_states=nfa_states_limit)
    Some(_) => None
  }
  let dfa_ok = nonlinear is None &&
    nfa is Some(_) &&
    can_use_dfa(ast.root()) &&
    !ast.flags().posix &&
    !ast.flags().reverse
  let (rev_nfa, classes) = match (dfa_ok, nfa) {
    (true, Some(fwd)) => (Some(fwd.reverse()), Some(build_char_classes(fwd)))
    _ => (None, None)
  }
  let prefilter = if ast.flags().reverse {
    Prefilter::none()
  } else {
    Prefilter::extract(ast)
  }
  {
    code,
    ngroups: ast.groups(),
    group_codes: state.group_codes,
    extra: state.extra,
    groupindex: ast.groupindex(),
    flags: ast.flags(),
    nfa,
    rev_nfa,
    classes,
    prefilter,
    nonlinear,
    dfa_ok,
    fuzzy_nfas: state.fuzzy_nfas,
  }
}
