///|
#derive(Debug)
priv enum MiniStmtSpec {
  LetBinding(String, Int32, Int32)
  BlockBinding(String, Int32)
  LambdaCall(String, Int32)
  MalformedLet
}

///|
fn MiniStmtSpec::render(self : MiniStmtSpec) -> String {
  match self {
    LetBinding(name, a, b) =>
      "let " + name + " = " + a.to_string() + " + " + b.to_string() + ";"
    BlockBinding(name, v) => "{ let " + name + " = " + v.to_string() + "; }"
    LambdaCall(name, v) =>
      "(" + name + ") => " + name + " + " + v.to_string() + ";"
    MalformedLet => "let = 1;"
  }
}

///|
#derive(Debug)
priv struct MiniEditSpec {
  start_ratio : Int32
  del_len : Int32
  inserted : String
}

///|
#derive(Debug)
priv struct MiniProgramCase {
  stmts : Array[MiniStmtSpec]
  edit1 : MiniEditSpec
  edit2 : MiniEditSpec
  use_multi_edit : Bool
}

///|
fn gen_mini_stmt(size : Int32, rs : @cqc.RandomState) -> MiniStmtSpec {
  let names = ["first", "second", "third", "alpha", "beta", "gamma", "x", "y"]
  let name = @cqc.elements(names).run(size, rs)
  let a = @cqc.int_range(1, 999, inclusive=true).run(size, rs)
  let b = @cqc.int_range(1, 999, inclusive=true).run(size, rs)
  match @cqc.int_range(0, 7, inclusive=true).run(size, rs) {
    0 | 1 | 2 => LetBinding(name, a, b)
    3 | 4 => BlockBinding(name, a)
    5 | 6 => LambdaCall(name, a)
    _ => MalformedLet
  }
}

///|
fn gen_mini_edit(size : Int32, rs : @cqc.RandomState) -> MiniEditSpec {
  let inserts = [
    "", "300", "let z = 9; ", "{ let q = 7; } ", " + 42", " => ", "(a) => a;",
    "@", "日本語", "let = ;", "   ",
  ]
  {
    start_ratio: @cqc.int_range(0, 99, inclusive=true).run(size, rs),
    del_len: @cqc.int_range(0, 8, inclusive=true).run(size, rs),
    inserted: @cqc.elements(inserts).run(size, rs),
  }
}

///|
impl @cqc.Arbitrary for MiniProgramCase with fn arbitrary(size, rs) {
  let count = @cqc.int_range(1, 6, inclusive=true).run(size, rs)
  let stmts : Array[MiniStmtSpec] = []
  for _ in 0..<count {
    stmts.push(gen_mini_stmt(size, rs))
  }
  {
    stmts,
    edit1: gen_mini_edit(size, rs),
    edit2: gen_mini_edit(size, rs),
    use_multi_edit: @cqc.elements([true, false]).run(size, rs),
  }
}

///|
impl @shrink.Shrink for MiniProgramCase with fn shrink(self) {
  let out : Array[MiniProgramCase] = []
  if self.stmts.length() > 1 {
    out.push({ ..self, stmts: self.stmts[:self.stmts.length() - 1].to_owned() })
  }
  if self.use_multi_edit {
    out.push({ ..self, use_multi_edit: false })
  }
  out.iter()
}

///|
fn MiniProgramCase::source(self : MiniProgramCase) -> String {
  self.stmts.map(s => s.render()).join(" ")
}

///|
fn make_single_change_set(
  src : String,
  edit : MiniEditSpec,
) -> @text_change.ChangeSet raise {
  let len = src.length()
  let start = if len == 0 { 0 } else { edit.start_ratio % (len + 1) }
  let max_del = len - start
  let delete_len = if edit.del_len > max_del { max_del } else { edit.del_len }
  @text_change.ChangeSet(source_length=len, changes=[
    @text_change.ReplaceRange(start~, delete_len~, inserted=edit.inserted),
  ])
}

///|
fn make_program_change_set(
  src : String,
  tc : MiniProgramCase,
) -> (@text_change.ChangeSet, Bool) raise {
  let len = src.length()
  if tc.use_multi_edit && len >= 6 {
    let mid = len / 2
    let s1 = tc.edit1.start_ratio % mid
    let d1_max = mid - s1
    let d1 = if tc.edit1.del_len > d1_max { d1_max } else { tc.edit1.del_len }
    let right_span = len - mid
    let s2 = mid + tc.edit2.start_ratio % (right_span + 1)
    let d2_max = len - s2
    let d2 = if tc.edit2.del_len > d2_max { d2_max } else { tc.edit2.del_len }
    let cs = @text_change.ChangeSet(source_length=len, changes=[
      @text_change.ReplaceRange(
        start=s1,
        delete_len=d1,
        inserted=tc.edit1.inserted,
      ),
      @text_change.ReplaceRange(
        start=s2,
        delete_len=d2,
        inserted=tc.edit2.inserted,
      ),
    ])
    (cs, true)
  } else {
    (make_single_change_set(src, tc.edit1), false)
  }
}

///|
test "property: incremental subtree reuse matches full parse across single and multi-edit ChangeSets" {
  let id = @diagnostic.SourceId("reuse-prop.mini")
  @qc.quick_check_fn_error(fn(tc : MiniProgramCase) raise {
    let src = tc.source()
    let (cs, is_multi) = make_program_change_set(src, tc)
    let reused = @testing.assert_changes_match_full_parse(
      src,
      cs,
      mini_language,
      source_id=id,
      label="prop edit",
    )
    let after = cs.apply(src).unwrap()
    let full = mini_language.parse_once(after, source_id=id)
    @qc.property(full.syntax.text() == after)
    |> @qc.classify(reused > 0, "reuse-fired")
    |> @qc.classify(is_multi, "multi-edit")
    |> @qc.classify(!full.diagnostics.is_empty(), "has-diagnostics")
    |> @qc.classify(after.contains("日本語"), "non-ascii")
  })
}

///|
test "property: stateful lexer incremental re-lex matches full parse across brace-depth edits" {
  let id = @diagnostic.SourceId("stateful-prop.mini")
  let stateful_lexer = @loom.StatefulLexer(
    initial_mode=0,
    step=fn(src, depth) {
      let step = step_mini(src)
      let next_depth = match step {
        Token(LBrace, ..) => depth + 1
        Token(RBrace, ..) => if depth > 0 { depth - 1 } else { 0 }
        _ => depth
      }
      (step, next_depth)
    },
    can_resume=depth => depth == 0,
  )
  let lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateful(stateful_lexer),
    parse=parse_root,
    reuse_threshold=4,
  )
  @qc.quick_check_fn_error(fn(tc : MiniProgramCase) raise {
    let src0 = tc.source()
    let parser = @loom.Parser(src0, lang, source_id=id)
    let cs1 = make_single_change_set(src0, tc.edit1)
    let snap1 = parser.apply_changes(cs1)
    let full1 = lang.parse_once(snap1.source, source_id=id)
    let cs2 = make_single_change_set(snap1.source, tc.edit2)
    let snap2 = parser.apply_changes(cs2)
    let full2 = lang.parse_once(snap2.source, source_id=id)
    @qc.property(
      snap1.syntax == full1.syntax &&
      snap1.diagnostics == full1.diagnostics &&
      snap2.syntax == full2.syntax &&
      snap2.diagnostics == full2.diagnostics,
    )
    |> @qc.classify(snap1.reuse_count > 0 || snap2.reuse_count > 0, "reused")
    |> @qc.classify(src0.contains("{"), "has-brace-depth")
  })
}

///|
test "property: automatic lookahead tracking prevents false reuse when peeked token changes" {
  let id = @diagnostic.SourceId("lookahead-prop.mini")
  let lookahead_lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    parse=fn(ctx) {
      if ctx.at(Let) {
        let _ = ctx.node(LetStmt, () => {
          ctx
          ..bump(KeywordTok)
          ..expect(Ident, as_=IdentTok)
          ..expect(Eq, as_=PunctTok)
          ..expect(IntLit, as_=IntTok)
          .expect(Semi, as_=PunctTok)
          if ctx.at(Let) {
            ctx.insert_empty(KeywordTok)
          }
        })
      }
      parse_root(ctx)
    },
    reuse_threshold=4,
  )
  @qc.quick_check_fn_error(fn(tc : MiniProgramCase) raise {
    let src = "let a = 1; " + tc.source()
    let cs = make_single_change_set(src, tc.edit1)
    let _ = @testing.assert_changes_match_full_parse(
      src,
      cs,
      lookahead_lang,
      source_id=id,
      label="lookahead invalidation",
    )
    @qc.property(true)
  })
}

///|
fn count_nodes_unmemoized(node : @seam.CstNode) -> Int32 {
  let mut count = 1
  for child in node.children() {
    count += count_nodes_unmemoized(child)
  }
  count
}

///|
test "property: CstFold matches unmemoized traversal and retains descendant cache after root hit" {
  let id = @diagnostic.SourceId("fold-prop.mini")
  @qc.quick_check_fn(fn(tc : MiniProgramCase) {
    let fold : @loom.CstFold[Int32] = @loom.CstFold(fn(node, recurse) {
      let mut count = 1
      for child in node.children() {
        count += recurse(child)
      }
      count
    })
    let src1 = tc.source()
    let s1 = mini_language.parse_once(src1, source_id=id)
    let c1 = fold.fold(s1.syntax.cst_node())
    let expected1 = count_nodes_unmemoized(s1.syntax.cst_node())
    let stats_after_first = fold.stats()
    // Second fold on identical root must hit root cache without evicting descendants.
    let c2 = fold.fold(s1.syntax.cst_node())
    let stats_after_hit = fold.stats()
    // Appending a new statement must reuse cached descendants from s1.
    let s2 = mini_language.parse_once(
      src1 + " let tail = 99 + 1;",
      source_id=id,
    )
    let c3 = fold.fold(s2.syntax.cst_node())
    let expected3 = count_nodes_unmemoized(s2.syntax.cst_node())
    let stats_after_edit = fold.stats()
    @qc.property(
      c1 == expected1 &&
      c2 == c1 &&
      c3 == expected3 &&
      stats_after_first.reused >= 0 &&
      stats_after_hit.reused == 1 &&
      stats_after_edit.reused > 0,
    )
  })
}

///|
test "property: Parser::apply_changes short-circuits empty ChangeSet without false damage" {
  let id = @diagnostic.SourceId("empty-change-prop.mini")
  @qc.quick_check_fn_error(fn(tc : MiniProgramCase) raise {
    let src = tc.source()
    let parser = @loom.Parser(src, mini_language, source_id=id)
    let s0 = parser.snapshot()
    let empty = @text_change.ChangeSet::empty(src.length())
    let s1 = parser.apply_changes(empty)
    @qc.property(
      s1.revision == 1 &&
      s1.reuse_count == 1 &&
      s1.syntax == s0.syntax &&
      s1.diagnostics == s0.diagnostics,
    )
  })
}

///|
#derive(Debug)
priv struct LeftRecCase {
  chain_lengths : Array[Int32]
  target_stmt : Int32
  replacement : String
}

///|
impl @cqc.Arbitrary for LeftRecCase with fn arbitrary(size, rs) {
  let stmt_count = @cqc.int_range(2, 5, inclusive=true).run(size, rs)
  let chain_lengths : Array[Int32] = []
  for _ in 0..<stmt_count {
    chain_lengths.push(@cqc.int_range(2, 4, inclusive=true).run(size, rs))
  }
  let target_stmt = @cqc.int_range(0, stmt_count - 1, inclusive=true).run(
    size, rs,
  )
  let replacement = @cqc.elements(["zeta", "123", "omega + tau", "x"]).run(
    size, rs,
  )
  { chain_lengths, target_stmt, replacement }
}

///|
impl @shrink.Shrink for LeftRecCase with fn shrink(self) {
  let out : Array[LeftRecCase] = []
  if self.chain_lengths.length() > 2 {
    let next_len = self.chain_lengths.length() - 1
    let next_target = if self.target_stmt >= next_len {
      next_len - 1
    } else {
      self.target_stmt
    }
    out.push({
      ..self,
      chain_lengths: self.chain_lengths[:next_len].to_owned(),
      target_stmt: next_target,
    })
  }
  out.iter()
}

///|
test "property: SyntaxContext::wrap records reuse metadata for left-recursive nodes" {
  let expr_lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    parse=fn(ctx) {
      while !ctx.at_eof() {
        let mut lhs = ctx.node(BinaryExpr, () => {
          if ctx.at(Ident) {
            ctx.bump(IdentTok)
          } else {
            ctx.bump(IntTok)
          }
        })
        while ctx.at(Plus) {
          lhs = ctx.wrap(lhs, BinaryExpr, () => {
            ctx.bump(PunctTok)
            if ctx.at(Ident) {
              ctx.bump(IdentTok)
            } else {
              ctx.bump(IntTok)
            }
          })
        }
        ignore(ctx.eat(Semi, as_=PunctTok))
      }
    },
    reuse_threshold=4,
  )
  let id = @diagnostic.SourceId("wrap-reuse-prop.mini")
  @qc.quick_check_fn_error(fn(tc : LeftRecCase) raise {
    let parts : Array[String] = []
    for i, len in tc.chain_lengths {
      let terms : Array[String] = []
      for j in 0..<len {
        terms.push("v" + i.to_string() + "_" + j.to_string())
      }
      parts.push(terms.join(" + ") + ";")
    }
    let old_src = parts.join(" ")
    let needle = "v" + tc.target_stmt.to_string() + "_0"
    let start = old_src.find(needle).unwrap()
    let cs = @text_change.ChangeSet(source_length=old_src.length(), changes=[
      @text_change.ReplaceRange(
        start~,
        delete_len=needle.length(),
        inserted=tc.replacement,
      ),
    ])
    let reused = @testing.assert_changes_match_full_parse(
      old_src,
      cs,
      expr_lang,
      source_id=id,
      label="wrap reuse",
    )
    @qc.property(reused > 0)
  })
}

///|
#derive(Debug)
priv struct SpeculativeCase {
  has_arrow : Array[Bool]
  flip_index : Int32
}

///|
impl @cqc.Arbitrary for SpeculativeCase with fn arbitrary(size, rs) {
  let count = @cqc.int_range(2, 6, inclusive=true).run(size, rs)
  let has_arrow : Array[Bool] = []
  for _ in 0..<count {
    has_arrow.push(@cqc.elements([true, false]).run(size, rs))
  }
  let flip_index = @cqc.int_range(0, count - 1, inclusive=true).run(size, rs)
  { has_arrow, flip_index }
}

///|
impl @shrink.Shrink for SpeculativeCase with fn shrink(self) {
  let out : Array[SpeculativeCase] = []
  if self.has_arrow.length() > 2 {
    let next_len = self.has_arrow.length() - 1
    let next_idx = if self.flip_index >= next_len {
      next_len - 1
    } else {
      self.flip_index
    }
    out.push({
      has_arrow: self.has_arrow[:next_len].to_owned(),
      flip_index: next_idx,
    })
  }
  out.iter()
}

///|
test "property: SyntaxContext::try_parse rolls back recorded_meta on Backtrack" {
  let spec_lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    parse=fn(ctx) {
      while !ctx.at_eof() {
        let matched = ctx.try_parse(fn() raise @loom.Backtrack {
          let _ = ctx.node(BlockStmt, () => {
            if ctx.at(Ident) {
              ctx.bump(IdentTok)
            }
          })
          if !ctx.at(Arrow) {
            raise @loom.Backtrack
          }
          ctx.bump(PunctTok)
        })
        if matched is None {
          let _ = ctx.node(BinaryExpr, () => {
            if ctx.at(Ident) {
              ctx.bump(IdentTok)
            } else {
              ctx.bump_as_error()
            }
          })
        }
        ignore(ctx.eat(Semi, as_=PunctTok))
      }
    },
    reuse_threshold=2,
  )
  let id = @diagnostic.SourceId("spec-rollback-prop.mini")
  @qc.quick_check_fn_error(fn(tc : SpeculativeCase) raise {
    let parts : Array[String] = []
    for i, arrow in tc.has_arrow {
      let name = "item" + i.to_string()
      parts.push(if arrow { name + " =>;" } else { name + ";" })
    }
    let old_src = parts.join(" ")
    let target_name = "item" + tc.flip_index.to_string()
    let name_pos = old_src.find(target_name).unwrap()
    let after_name = name_pos + target_name.length()
    let cs = if tc.has_arrow[tc.flip_index] {
      @text_change.ChangeSet(source_length=old_src.length(), changes=[
        @text_change.ReplaceRange(start=after_name, delete_len=3, inserted=""),
      ])
    } else {
      @text_change.ChangeSet(source_length=old_src.length(), changes=[
        @text_change.ReplaceRange(
          start=after_name,
          delete_len=0,
          inserted=" =>",
        ),
      ])
    }
    let _ = @testing.assert_changes_match_full_parse(
      old_src,
      cs,
      spec_lang,
      source_id=id,
      label="speculative meta rollback",
    )
    @qc.property(true)
    |> @qc.classify(!tc.has_arrow[tc.flip_index], "add-arrow")
    |> @qc.classify(tc.has_arrow[tc.flip_index], "remove-arrow")
  })
}

///|
#derive(Debug)
priv struct SiblingListCase {
  homogeneous : Bool
  count : Int32
  edit1_idx : Int32
  edit2_idx : Int32
}

///|
impl @cqc.Arbitrary for SiblingListCase with fn arbitrary(size, rs) {
  let homogeneous = @cqc.elements([true, false]).run(size, rs)
  // Span both <= 8 (linear path) and > 8 (binary-search child_ends path).
  let count = @cqc.frequency([
    (1, @cqc.int_range(4, 8, inclusive=true)),
    (3, @cqc.int_range(9, 24, inclusive=true)),
  ]).run(size, rs)
  let edit1_idx = @cqc.int_range(0, count - 1, inclusive=true).run(size, rs)
  let edit2_idx = @cqc.int_range(0, count - 1, inclusive=true).run(size, rs)
  { homogeneous, count, edit1_idx, edit2_idx }
}

///|
impl @shrink.Shrink for SiblingListCase with fn shrink(self) {
  let out : Array[SiblingListCase] = []
  if self.count > 4 {
    let next = self.count - 1
    out.push({
      ..self,
      count: next,
      edit1_idx: if self.edit1_idx >= next { next - 1 } else { self.edit1_idx },
      edit2_idx: if self.edit2_idx >= next { next - 1 } else { self.edit2_idx },
    })
  }
  out.iter()
}

///|
test "property: reuse cursor resolves flat heterogeneous and >8 homogeneous sibling lists across edits" {
  let id = @diagnostic.SourceId("sibling-reuse-prop.mini")
  @qc.quick_check_fn_error(fn(tc : SiblingListCase) raise {
    let sb = StringBuilder()
    for i in 0..<tc.count {
      if tc.homogeneous || i % 2 == 0 {
        sb.write_string("let item" + i.to_string() + " = 12345;\n")
      } else {
        sb.write_string("{ let item" + i.to_string() + " = 12345; }\n")
      }
    }
    let src0 = sb.to_string()
    let parser = @loom.Parser(src0, mini_language, source_id=id)
    let needle1 = "item" + tc.edit1_idx.to_string() + " = 12345"
    let pos1 = src0.find(needle1).unwrap() +
      ("item" + tc.edit1_idx.to_string() + " = ").length()
    let cs1 = @text_change.ChangeSet(source_length=src0.length(), changes=[
      @text_change.ReplaceRange(start=pos1, delete_len=5, inserted="67890"),
    ])
    let snap1 = parser.apply_changes(cs1)
    let full1 = mini_language.parse_once(snap1.source, source_id=id)

    let needle2 = "item" + tc.edit2_idx.to_string() + " = "
    let pos2 = snap1.source.find(needle2).unwrap() + needle2.length()
    let cs2 = @text_change.ChangeSet(
      source_length=snap1.source.length(),
      changes=[
        @text_change.ReplaceRange(start=pos2, delete_len=5, inserted="77777"),
      ],
    )
    let snap2 = parser.apply_changes(cs2)
    let full2 = mini_language.parse_once(snap2.source, source_id=id)
    @qc.property(
      snap1.syntax == full1.syntax &&
      snap2.syntax == full2.syntax &&
      snap1.reuse_count > 0 &&
      snap2.reuse_count > 0,
    )
    |> @qc.classify(tc.homogeneous && tc.count > 8, "homogeneous-indexed")
    |> @qc.classify(!tc.homogeneous && tc.count > 8, "heterogeneous-indexed")
    |> @qc.classify(tc.count <= 8, "small-linear")
  })
}

///|
#derive(Debug)
priv struct AlignedWrapCase {
  wrapped : Array[Bool]
  edit1_idx : Int32
  edit2_idx : Int32
}

///|
impl @cqc.Arbitrary for AlignedWrapCase with fn arbitrary(size, rs) {
  let count = @cqc.int_range(3, 6, inclusive=true).run(size, rs)
  let wrapped : Array[Bool] = []
  for _ in 0..<count {
    wrapped.push(@cqc.elements([true, false]).run(size, rs))
  }
  // Ensure at least one wrapped statement exists so wrap+reuse is always exercised.
  wrapped[0] = true
  let edit1_idx = @cqc.int_range(0, count - 1, inclusive=true).run(size, rs)
  let edit2_idx = @cqc.int_range(0, count - 1, inclusive=true).run(size, rs)
  { wrapped, edit1_idx, edit2_idx }
}

///|
impl @shrink.Shrink for AlignedWrapCase with fn shrink(self) {
  let out : Array[AlignedWrapCase] = []
  if self.wrapped.length() > 3 {
    let next = self.wrapped.length() - 1
    out.push({
      wrapped: self.wrapped[:next].to_owned(),
      edit1_idx: if self.edit1_idx >= next { next - 1 } else { self.edit1_idx },
      edit2_idx: if self.edit2_idx >= next { next - 1 } else { self.edit2_idx },
    })
  }
  out.iter()
}

///|
test "property: reuse alignment holds across SyntheticZeroWidth tokens and wrapped Reuse nodes" {
  let aligned_lang = @loom.Language(
    lexer=Stateless(step_mini),
    parse=fn(ctx) {
      while !ctx.at_eof() {
        if ctx.at(Let) {
          ctx.insert_empty(KeywordTok)
          let inner = ctx.node(LetStmt, fn() {
            ctx.bump(KeywordTok)
            ignore(ctx.eat(Ident, as_=IdentTok))
            ignore(ctx.eat(Eq, as_=PunctTok))
            ignore(ctx.eat(IntLit, as_=IntTok))
            ignore(ctx.eat(Semi, as_=PunctTok))
          })
          if ctx.at(Plus) {
            ignore(
              ctx.wrap(inner, BlockStmt, fn() {
                ctx.bump(PunctTok)
                ignore(ctx.eat(IntLit, as_=IntTok))
                ignore(ctx.eat(Semi, as_=PunctTok))
              }),
            )
          }
        } else {
          ctx.bump_as_error()
        }
      }
    },
    reuse_threshold=4,
  )
  let id = @diagnostic.SourceId("aligned-reuse-prop.mini")
  @qc.quick_check_fn_error(fn(tc : AlignedWrapCase) raise {
    let sb = StringBuilder()
    for i, is_wrapped in tc.wrapped {
      sb.write_string("let v" + i.to_string() + " = 111;")
      if is_wrapped {
        sb.write_string(" + 222;")
      }
      sb.write_string("\n")
    }
    let src0 = sb.to_string()
    let parser = @loom.Parser(src0, aligned_lang, source_id=id)
    // Edit 1: modify the trailing "+ 222;" of wrapped stmt 0 (so its inner LetStmt is reused & wrapped).
    let pos1 = src0.find("222").unwrap()
    let cs1 = @text_change.ChangeSet(source_length=src0.length(), changes=[
      @text_change.ReplaceRange(start=pos1, delete_len=3, inserted="999"),
    ])
    let snap1 = parser.apply_changes(cs1)
    let full1 = aligned_lang.parse_once(snap1.source, source_id=id)

    // Edit 2: modify stmt `edit2_idx`'s literal across the second revision.
    let needle2 = "let v" + tc.edit2_idx.to_string() + " = "
    let pos2 = snap1.source.find(needle2).unwrap() + needle2.length()
    let cs2 = @text_change.ChangeSet(
      source_length=snap1.source.length(),
      changes=[
        @text_change.ReplaceRange(start=pos2, delete_len=3, inserted="555"),
      ],
    )
    let snap2 = parser.apply_changes(cs2)
    let full2 = aligned_lang.parse_once(snap2.source, source_id=id)
    @qc.property(
      snap1.syntax == full1.syntax &&
      snap2.syntax == full2.syntax &&
      snap1.reuse_count > 0 &&
      snap2.reuse_count > 0,
    )
  })
}
