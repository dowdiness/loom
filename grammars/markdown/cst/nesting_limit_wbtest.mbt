///|
/// The Markdown language with a limit low enough for short sources to cross.
fn shallow_language(
  max_depth : Int32,
) -> @loom.Language[@token.Token, @syntax.SyntaxKind] {
  @loom.Language::stateful(
    lexer=@lexer.new(),
    token_kind~,
    initial_state=ContainerState::root(),
    parse=parse_root,
    reuse_threshold=0,
    max_depth~,
  )
}

///|
fn cst_height(node : @seam.CstNode) -> Int32 {
  1 +
  node
  .children()
  .iter()
  .fold(init=0, (height, child) => height.max(cst_height(child)))
}

///|
fn ir_height(node : @ir.Node) -> Int32 {
  1 +
  node
  .children()
  .iter()
  .fold(init=0, (height, child) => height.max(ir_height(child)))
}

///|
/// Random documents and edits that keep crossing the limit: nothing aborts, no
/// text is lost, neither tree outgrows the limit, and an incremental parse agrees with a full one.
test "edits across the nesting limit match a full parse" {
  let source_id = @diagnostic.SourceId("markdown-nesting-limit")
  let block = [
    ">", "> ", "> ", "- ", "- ", "- ", "1. ", "  ", "    ", "\t", "\n", "\n", "\n\n",
    "a", "# ", "---", "```", "<div>", "<!--", "\\", "[r]: /u", "[ ] ",
  ]
  let inline = [
    "[", "[", "[", "](u)", "][r]", "![", "*a ", "**a ", " b*", " b**", "_", "`",
    "a", "\n", "\n> ", "]", "<b>", "(", ")", "- ", "\\", "[r]", "<!--",
  ]
  let references = [
    "[", "[", "![", "![", "a", "][r]", "][r]", "][r]", "][]", "]", "*a ", " b*",
    "](u)", "\n",
  ]
  let mut seed = 5177U
  let next = (bound : Int32) => {
    seed = seed * 1664525U + 1013904223U
    ((seed >> 12) % bound.reinterpret_as_uint()).reinterpret_as_int()
  }
  let mut crossed = 0
  for round in 0..<6000 {
    let pool = [block, inline, references][round % 3]
    let max_depth = 1 + next(3)
    let language = shallow_language(max_depth)
    let builder = StringBuilder()
    for _ in 0..<(6 + next(30)) {
      builder.write_string(pool[next(pool.length())])
    }
    // Lowering pairs brackets again, once a definition exists.
    builder.write_string("\n\n[r]: /u")
    let source = builder.to_string()
    let start = next(source.length() + 1)
    let end = (start + next(4)).min(source.length())
    let text = if next(3) == 0 { "" } else { pool[next(pool.length())] }
    let changes = @text_change.ChangeSet::replace(
      old_length=source.length(),
      start~,
      end~,
      text~,
    )
    ignore(
      @testing.assert_changes_match_full_parse(
        source,
        changes,
        language,
        source_id~,
        label="\{source.escape()} [\{start}, \{end}) -> \{text.escape()}",
      ),
    )
    let updated = changes.apply(source)
    let snapshot = language.parse_once(updated, source_id~)
    let cst = snapshot.syntax.cst_node()
    assert_eq(cst.text(), updated)
    if snapshot.diagnostics
      .items()
      .any(d => d.message.contains("nesting depth")) {
      crossed += 1
    }
    let ir = @ir.from_cst(source_id, cst, updated)
    ignore(@ir.to_html(ir))
    // Under the root, the last list to open adds its item, a paragraph, a leaf
    // and an error inside it.
    assert_true(cst_height(cst) <= max_depth + 6, msg=updated.escape())
    assert_true(ir_height(ir) <= max_depth + 6, msg=updated.escape())
  }
  assert_true(crossed > 200)
}
