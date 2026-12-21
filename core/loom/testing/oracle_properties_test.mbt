///|
using @quickcheck {
  trait Arbitrary,
  trait Shrink,
  type Generator,
  check,
  classify,
  elements,
  frequency,
  int_range,
  pure,
}

///|
#derive(Debug)
priv enum MiniStmtSpec {
  LetBinding(String, Int32, Int32)
  BlockBinding(String, Int32)
  LambdaCall(String, Int32)
  MalformedLet
}

///|
impl Shrink for MiniStmtSpec

///|
fn MiniStmtSpec::render(self : MiniStmtSpec) -> String {
  match self {
    LetBinding(name, a, b) => "let \{name} = \{a} + \{b};"
    BlockBinding(name, v) => "{ let \{name} = \{v}; }"
    LambdaCall(name, v) => "(\{name}) => \{name} + \{v};"
    MalformedLet => "let = 1;"
  }
}

///|
#derive(Debug)
priv struct MiniEditSpec {
  start_pct : Int32
  del_len : Int32
  inserted : String
}

///|
#derive(Debug)
priv struct MiniProgram {
  stmts : Array[MiniStmtSpec]
}

///|
#derive(Debug)
priv struct SingleEditCase {
  program : MiniProgram
  edit : MiniEditSpec
}

///|
#derive(Debug)
priv struct TwoEditCase {
  program : MiniProgram
  edit1 : MiniEditSpec
  edit2 : MiniEditSpec
}

///|
#derive(Debug)
priv struct MultiEditCase {
  program : MiniProgram
  edit1 : MiniEditSpec
  edit2 : MiniEditSpec
  use_multi_edit : Bool
}

///|
fn gen_mini_stmt() -> Generator[MiniStmtSpec] {
  let names = elements([
    "first", "second", "third", "alpha", "beta", "gamma", "x", "y",
  ])
  let num = int_range(1, 999, inclusive=true)
  frequency([
    (3U, names.zip_with3(num, num, (n, a, b) => LetBinding(n, a, b))),
    (2U, names.zip_with(num, (n, v) => BlockBinding(n, v))),
    (2U, names.zip_with(num, (n, v) => LambdaCall(n, v))),
    (1U, pure(MalformedLet)),
  ])
}

///|
fn gen_mini_program() -> Generator[MiniProgram] {
  int_range(1, 6, inclusive=true)
  .flat_map(count => gen_mini_stmt().array_with_size(count))
  .map(stmts => { stmts, })
}

///|
fn gen_mini_edit() -> Generator[MiniEditSpec] {
  let inserts = elements([
    "", "300", "let z = 9; ", "{ let q = 7; } ", " + 42", " => ", "(a) => a;", "@",
    "日本語", "let = ;", "   ",
  ])
  int_range(0, 100, inclusive=true).zip_with3(
    int_range(0, 8, inclusive=true),
    inserts,
    (start_pct, del_len, inserted) => { start_pct, del_len, inserted, },
  )
}

///|
impl Arbitrary for MiniProgram with fn arbitrary(size, rs) {
  gen_mini_program().run(size, rs)
}

///|
impl Shrink for MiniProgram with fn shrink(self) {
  Shrink::shrink(self.stmts)
  .filter(stmts => !stmts.is_empty())
  .map(stmts => { stmts, })
}

///|
fn MiniProgram::source(self : MiniProgram) -> String {
  self.stmts.map(s => s.render()).join(" ")
}

///|
impl Arbitrary for SingleEditCase with fn arbitrary(size, rs) {
  gen_mini_program()
  .zip_with(gen_mini_edit(), (program, edit) => { program, edit, })
  .run(size, rs)
}

///|
impl Shrink for SingleEditCase with fn shrink(self) {
  Shrink::shrink(self.program).map(program => { ..self, program, })
}

///|
impl Arbitrary for TwoEditCase with fn arbitrary(size, rs) {
  gen_mini_program()
  .zip_with3(gen_mini_edit(), gen_mini_edit(), (program, edit1, edit2) => {
    program,
    edit1,
    edit2,
  })
  .run(size, rs)
}

///|
impl Shrink for TwoEditCase with fn shrink(self) {
  Shrink::shrink(self.program).map(program => { ..self, program, })
}

///|
impl Arbitrary for MultiEditCase with fn arbitrary(size, rs) {
  let gen_edits = gen_mini_edit().zip_with3(
    gen_mini_edit(),
    elements([true, false]),
    (edit1, edit2, use_multi_edit) => (edit1, edit2, use_multi_edit),
  )
  gen_mini_program()
  .zip_with(gen_edits, (program, edits) => {
    program,
    edit1: edits.0,
    edit2: edits.1,
    use_multi_edit: edits.2,
  })
  .run(size, rs)
}

///|
impl Shrink for MultiEditCase with fn shrink(self) {
  let shrink_prog = Shrink::shrink(self.program).map(program => {
    ..self,
    program,
  })
  let shrink_multi = if self.use_multi_edit {
    Iter::singleton({ ..self, use_multi_edit: false, })
  } else {
    Iter::empty()
  }
  shrink_prog.concat(shrink_multi)
}

///|
fn make_single_change_set(
  src : String,
  edit : MiniEditSpec,
) -> @text_change.ChangeSet raise {
  let len = src.length()
  let start = edit.start_pct * len / 100
  let delete_len = @cmp.minimum(edit.del_len, len - start)
  @text_change.ChangeSet(source_length=len, changes=[
    @text_change.ReplaceRange(start~, delete_len~, inserted=edit.inserted),
  ])
}

///|
fn make_program_change_set(
  src : String,
  tc : MultiEditCase,
) -> (@text_change.ChangeSet, Bool) raise {
  let len = src.length()
  if tc.use_multi_edit && len >= 6 {
    let mid = len / 2
    let s1 = tc.edit1.start_pct * (mid - 1) / 100
    let d1 = @cmp.minimum(tc.edit1.del_len, mid - s1)
    let right_span = len - mid
    let s2 = mid + tc.edit2.start_pct * right_span / 100
    let d2 = @cmp.minimum(tc.edit2.del_len, len - s2)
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
  check(
    (tc : MultiEditCase) => {
      let src = tc.program.source()
      let (cs, _) = make_program_change_set(src, tc)
      let _ = @testing.assert_changes_match_full_parse(
        src,
        cs,
        mini_language,
        source_id=id,
        label="prop edit",
      )
      let after = cs.apply(src).unwrap()
      let full = mini_language.parse_once(after, source_id=id)
      full.syntax.text() == after
    },
    observe=tc => {
      [
        classify(tc.use_multi_edit, "multi-edit"),
        classify(
          tc.program.stmts.iter().any(s => s is MalformedLet),
          "has-malformed-stmt",
        ),
        classify(
          tc.edit1.inserted.contains("日本語") ||
          tc.edit2.inserted.contains("日本語"),
          "non-ascii",
        ),
      ]
    },
    counterexample_context=tc => {
      "source: \{tc.program.source()} (multi=\{tc.use_multi_edit})"
    },
  )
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
  check(
    (tc : TwoEditCase) => {
      let src0 = tc.program.source()
      let parser = @loom.Parser(src0, lang, source_id=id)
      let cs1 = make_single_change_set(src0, tc.edit1)
      let snap1 = parser.apply_changes(cs1)
      let full1 = lang.parse_once(snap1.source, source_id=id)
      guard snap1.syntax == full1.syntax &&
        snap1.diagnostics == full1.diagnostics else {
        return false
      }
      let cs2 = make_single_change_set(snap1.source, tc.edit2)
      let snap2 = parser.apply_changes(cs2)
      let full2 = lang.parse_once(snap2.source, source_id=id)
      snap2.syntax == full2.syntax && snap2.diagnostics == full2.diagnostics
    },
    observe=tc => {
      [
        classify(
          tc.program.stmts.iter().any(s => s is BlockBinding(_)),
          "has-brace-depth",
        ),
      ]
    },
    counterexample_context=tc => "source: \{tc.program.source()}",
  )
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
  check(
    (tc : SingleEditCase) => {
      let src = "let a = 1; \{tc.program.source()}"
      let cs = make_single_change_set(src, tc.edit)
      let _ = @testing.assert_changes_match_full_parse(
        src,
        cs,
        lookahead_lang,
        source_id=id,
        label="lookahead invalidation",
      )
      true
    },
    counterexample_context=tc => "source: let a = 1; \{tc.program.source()}",
  )
}

///|
fn count_nodes_unmemoized(node : @seam.CstNode) -> Int32 {
  node
  .children()
  .fold(init=1, (acc, child) => acc + count_nodes_unmemoized(child))
}

///|
test "property: CstFold matches unmemoized traversal and retains descendant cache after root hit" {
  let id = @diagnostic.SourceId("fold-prop.mini")
  check(
    (tc : MiniProgram) => {
      let fold : @loom.CstFold[Int32] = @loom.CstFold((node, recurse) => {
        node.children().fold(init=1, (acc, child) => acc + recurse(child))
      })
      let src1 = tc.source()
      let s1 = mini_language.parse_once(src1, source_id=id)
      let c1 = fold.fold(s1.syntax.cst_node())
      let expected1 = count_nodes_unmemoized(s1.syntax.cst_node())
      let stats_after_first = fold.stats()
      guard c1 == expected1 && stats_after_first.reused >= 0 else {
        return false
      }
      // Second fold on identical root must hit root cache without evicting descendants.
      let c2 = fold.fold(s1.syntax.cst_node())
      let stats_after_hit = fold.stats()
      guard c2 == c1 && stats_after_hit.reused == 1 else { return false }
      // Appending a new statement must reuse cached descendants from s1.
      let s2 = mini_language.parse_once(
        "\{src1} let tail = 99 + 1;",
        source_id=id,
      )
      let c3 = fold.fold(s2.syntax.cst_node())
      let expected3 = count_nodes_unmemoized(s2.syntax.cst_node())
      let stats_after_edit = fold.stats()
      c3 == expected3 && stats_after_edit.reused > 0
    },
    counterexample_context=tc => "source: \{tc.source()}",
  )
}

///|
test "property: Parser::apply_changes short-circuits empty ChangeSet without false damage" {
  let id = @diagnostic.SourceId("empty-change-prop.mini")
  check(
    (tc : MiniProgram) => {
      let src = tc.source()
      let parser = @loom.Parser(src, mini_language, source_id=id)
      let s0 = parser.snapshot()
      let empty = @text_change.ChangeSet::empty(src.length())
      let s1 = parser.apply_changes(empty)
      s1.revision == 1 &&
      s1.reuse_count == 1 &&
      s1.syntax == s0.syntax &&
      s1.diagnostics == s0.diagnostics
    },
    counterexample_context=tc => "source: \{tc.source()}",
  )
}

///|
#derive(Debug)
priv struct LeftRecCase {
  chain_lengths : Array[Int32]
  target_stmt : Int32
  replacement : String
}

///|
impl Arbitrary for LeftRecCase with fn arbitrary(size, rs) {
  int_range(2, 5, inclusive=true)
  .flat_map(stmt_count => {
    int_range(2, 4, inclusive=true)
    .array_with_size(stmt_count)
    .zip_with3(
      int_range(0, stmt_count - 1, inclusive=true),
      elements(["zeta", "123", "omega + tau", "x"]),
      (chain_lengths, target_stmt, replacement) => {
        chain_lengths,
        target_stmt,
        replacement,
      },
    )
  })
  .run(size, rs)
}

///|
impl Shrink for LeftRecCase with fn shrink(self) {
  Shrink::shrink(self.chain_lengths)
  .filter(chains => chains.length() >= 2 && chains.iter().all(n => n >= 2))
  .map(chain_lengths => {
    ..self,
    chain_lengths,
    target_stmt: @cmp.minimum(self.target_stmt, chain_lengths.length() - 1),
  })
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
  check(
    (tc : LeftRecCase) => {
      let old_src = [
        for i, len in tc.chain_lengths => {
          let terms = [ for j in 0..<len => "v\{i}_\{j}" ].join(" + ")
          "\{terms};"
        }
      ].join(" ")
      let needle = "v\{tc.target_stmt}_0"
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
      reused > 0
    },
    counterexample_context=tc => {
      "target_stmt=\{tc.target_stmt}, replacement=\{tc.replacement}"
    },
  )
}

///|
#derive(Debug)
priv struct SpeculativeCase {
  has_arrow : Array[Bool]
  flip_index : Int32
}

///|
impl Arbitrary for SpeculativeCase with fn arbitrary(size, rs) {
  int_range(2, 6, inclusive=true)
  .flat_map(count => {
    elements([true, false])
    .array_with_size(count)
    .zip_with(int_range(0, count - 1, inclusive=true), (has_arrow, flip_index) => {
      has_arrow,
      flip_index,
    })
  })
  .run(size, rs)
}

///|
impl Shrink for SpeculativeCase with fn shrink(self) {
  Shrink::shrink(self.has_arrow)
  .filter(arr => arr.length() >= 2)
  .map(has_arrow => {
    has_arrow,
    flip_index: @cmp.minimum(self.flip_index, has_arrow.length() - 1),
  })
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
  check(
    (tc : SpeculativeCase) => {
      let old_src = [
        for i, arrow in tc.has_arrow => {
          if arrow {
            "item\{i} =>;"
          } else {
            "item\{i};"
          }
        }
      ].join(" ")
      let target_name = "item\{tc.flip_index}"
      let after_name = old_src.find(target_name).unwrap() + target_name.length()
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
      true
    },
    observe=tc => {
      [
        classify(!tc.has_arrow[tc.flip_index], "add-arrow"),
        classify(tc.has_arrow[tc.flip_index], "remove-arrow"),
      ]
    },
  )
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
impl Arbitrary for SiblingListCase with fn arbitrary(size, rs) {
  // Span both <= 8 (linear path) and > 8 (binary-search child_ends path).
  let gen_count = frequency([
    (1U, int_range(4, 8, inclusive=true)),
    (3U, int_range(9, 24, inclusive=true)),
  ])
  gen_count
  .flat_map(count => {
    let idx = int_range(0, count - 1, inclusive=true)
    elements([true, false]).zip_with3(idx, idx, (
      homogeneous,
      edit1_idx,
      edit2_idx,
    ) => { homogeneous, count, edit1_idx, edit2_idx, })
  })
  .run(size, rs)
}

///|
impl Shrink for SiblingListCase with fn shrink(self) {
  Shrink::shrink(self.count)
  .filter(next => next >= 4)
  .map(next => {
    ..self,
    count: next,
    edit1_idx: @cmp.minimum(self.edit1_idx, next - 1),
    edit2_idx: @cmp.minimum(self.edit2_idx, next - 1),
  })
}

///|
test "property: reuse cursor resolves flat heterogeneous and >8 homogeneous sibling lists across edits" {
  let id = @diagnostic.SourceId("sibling-reuse-prop.mini")
  check(
    (tc : SiblingListCase) => {
      let src0 = [
        for i in 0..<tc.count => {
          if tc.homogeneous || i % 2 == 0 {
            "let item\{i} = 12345;\n"
          } else {
            "{ let item\{i} = 12345; }\n"
          }
        }
      ].join("")
      let parser = @loom.Parser(src0, mini_language, source_id=id)
      let prefix1 = "item\{tc.edit1_idx} = "
      let pos1 = src0.find("\{prefix1}12345").unwrap() + prefix1.length()
      let cs1 = @text_change.ChangeSet(source_length=src0.length(), changes=[
        @text_change.ReplaceRange(start=pos1, delete_len=5, inserted="67890"),
      ])
      let untouched = tc.count - 1
      let snap1 = parser.apply_changes(cs1)
      let full1 = mini_language.parse_once(snap1.source, source_id=id)
      guard snap1.syntax == full1.syntax && snap1.reuse_count >= untouched else {
        return false
      }

      let needle2 = "item\{tc.edit2_idx} = "
      let pos2 = snap1.source.find(needle2).unwrap() + needle2.length()
      let cs2 = @text_change.ChangeSet(source_length=snap1.source.length(), changes=[
        @text_change.ReplaceRange(start=pos2, delete_len=5, inserted="77777"),
      ])
      let snap2 = parser.apply_changes(cs2)
      let full2 = mini_language.parse_once(snap2.source, source_id=id)
      snap2.syntax == full2.syntax && snap2.reuse_count >= untouched
    },
    observe=tc => {
      [
        classify(tc.homogeneous && tc.count > 8, "homogeneous-indexed"),
        classify(!tc.homogeneous && tc.count > 8, "heterogeneous-indexed"),
        classify(tc.count <= 8, "small-linear"),
      ]
    },
  )
}

///|
#derive(Debug)
priv struct AlignedWrapCase {
  wrapped : Array[Bool]
  edit1_idx : Int32
  edit2_idx : Int32
}

///|
impl Arbitrary for AlignedWrapCase with fn arbitrary(size, rs) {
  int_range(3, 6, inclusive=true)
  .flat_map(count => {
    let idx = int_range(0, count - 1, inclusive=true)
    elements([true, false])
    .array_with_size(count - 1)
    .zip_with3(idx, idx, (tail, edit1_idx, edit2_idx) => {
      // Ensure stmt 0 is always wrapped so wrap+reuse is always exercised.
      wrapped: [true, ..tail],
      edit1_idx,
      edit2_idx,
    })
  })
  .run(size, rs)
}

///|
impl Shrink for AlignedWrapCase with fn shrink(self) {
  Shrink::shrink(self.wrapped)
  .filter(w => w.length() >= 3 && w[0])
  .map(wrapped => {
    wrapped,
    edit1_idx: @cmp.minimum(self.edit1_idx, wrapped.length() - 1),
    edit2_idx: @cmp.minimum(self.edit2_idx, wrapped.length() - 1),
  })
}

///|
test "property: reuse alignment holds across SyntheticZeroWidth tokens and wrapped Reuse nodes" {
  let aligned_lang = @loom.Language(
    lexer=Stateless(step_mini),
    parse=fn(ctx) {
      while !ctx.at_eof() {
        if ctx.at(Let) {
          ctx.insert_empty(KeywordTok)
          let inner = ctx.node(LetStmt, () => {
            ctx.bump(KeywordTok)
            ignore(ctx.eat(Ident, as_=IdentTok))
            ignore(ctx.eat(Eq, as_=PunctTok))
            ignore(ctx.eat(IntLit, as_=IntTok))
            ignore(ctx.eat(Semi, as_=PunctTok))
          })
          if ctx.at(Plus) {
            ignore(
              ctx.wrap(inner, BlockStmt, () => {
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
  check((tc : AlignedWrapCase) => {
    let src0 = [
      for i, is_wrapped in tc.wrapped => {
        let suffix = if is_wrapped { " + 222;" } else { "" }
        "let v\{i} = 111;\{suffix}\n"
      }
    ].join("")
    let parser = @loom.Parser(src0, aligned_lang, source_id=id)
    // Edit 1: modify the trailing "+ 222;" of wrapped stmt 0 (so its inner LetStmt is reused & wrapped).
    let pos1 = src0.find("222").unwrap()
    let cs1 = @text_change.ChangeSet(source_length=src0.length(), changes=[
      @text_change.ReplaceRange(start=pos1, delete_len=3, inserted="999"),
    ])
    let untouched = tc.wrapped.length() - 1
    let snap1 = parser.apply_changes(cs1)
    let full1 = aligned_lang.parse_once(snap1.source, source_id=id)
    // Edit 1 only touches "+ 222;" of stmt 0, so its inner LetStmt is reused too.
    guard snap1.syntax == full1.syntax &&
      snap1.reuse_count >= tc.wrapped.length() else {
      return false
    }

    // Edit 2: modify stmt `edit2_idx`'s literal across the second revision.
    let needle2 = "let v\{tc.edit2_idx} = "
    let pos2 = snap1.source.find(needle2).unwrap() + needle2.length()
    let cs2 = @text_change.ChangeSet(source_length=snap1.source.length(), changes=[
      @text_change.ReplaceRange(start=pos2, delete_len=3, inserted="555"),
    ])
    let snap2 = parser.apply_changes(cs2)
    let full2 = aligned_lang.parse_once(snap2.source, source_id=id)
    snap2.syntax == full2.syntax && snap2.reuse_count >= untouched
  })
}

///|
#derive(Debug)
priv struct WrapDiagCase {
  has_plus : Array[Bool]
  has_rhs : Array[Bool]
}

///|
impl Arbitrary for WrapDiagCase with fn arbitrary(size, rs) {
  int_range(1, 4, inclusive=true)
  .flat_map(n => {
    elements([true, false])
    .array_with_size(n)
    .zip_with(elements([true, false]).array_with_size(n), (has_plus, has_rhs) => {
      has_plus,
      has_rhs,
    })
  })
  .run(size, rs)
}

///|
impl Shrink for WrapDiagCase with fn shrink(self) {
  let n = self.has_plus.length()
  if n <= 1 {
    return Iter::empty()
  }
  Iter::singleton({
    has_plus: self.has_plus[:n - 1].to_owned(),
    has_rhs: self.has_rhs[:n - 1].to_owned(),
  })
}

///|
test "property: incremental reuse matches full parse when diagnostics occur before and inside wrap" {
  let diag_wrap_lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    parse=fn(ctx) {
      while !ctx.at_eof() {
        let mut lhs = ctx.node(BinaryExpr, () => {
          if ctx.at(Ident) {
            ctx.bump(IdentTok)
          } else {
            ctx.bump_as_error()
          }
        })
        while ctx.at(Plus) || ctx.at(Ident) {
          ctx.expect(Plus, as_=PunctTok)
          lhs = ctx.wrap(lhs, BinaryExpr, () => ctx.expect(Ident, as_=IdentTok))
        }
        ignore(ctx.eat(Semi, as_=PunctTok))
      }
    },
    reuse_threshold=4,
  )
  let id = @diagnostic.SourceId("wrap-diag-prop.mini")
  check(
    (tc : WrapDiagCase) => {
      let sb = StringBuilder()
      sb.write_string("alpha")
      for i in 0..<tc.has_plus.length() {
        if tc.has_plus[i] {
          sb.write_string(" +")
        }
        if tc.has_rhs[i] {
          sb.write_string(" rhs\{i}")
        }
      }
      sb.write_string("; gamma;")
      let src0 = sb.to_string()
      let start = src0.find("gamma").unwrap()
      let cs = @text_change.ChangeSet(source_length=src0.length(), changes=[
        @text_change.ReplaceRange(start~, delete_len=5, inserted="delta"),
      ])
      let _ = @testing.assert_changes_match_full_parse(
        src0,
        cs,
        diag_wrap_lang,
        source_id=id,
        label="wrap diag preservation",
      )
      true
    },
    observe=tc => {
      let mut missing_plus = false
      let mut missing_rhs = false
      for i in 0..<tc.has_plus.length() {
        if !tc.has_plus[i] && tc.has_rhs[i] {
          missing_plus = true
        }
        if tc.has_plus[i] && !tc.has_rhs[i] {
          missing_rhs = true
        }
      }
      [
        classify(missing_plus, "missing-plus-before-wrap"),
        classify(missing_rhs, "missing-rhs-inside-wrap"),
      ]
    },
  )
}
