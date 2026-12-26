///|
/// Whitebox tests for MoonBit 1.0 `@loom.TokenKinds` and `@loom.SyntaxKinds` generation.

///|
test "emit_token_impls emits @loom.TokenKinds for unit Error and Eof" {
  let src =
    #|#loom.token
    #|pub(all) enum Token {
    #|  #loom.punct("{")
    #|  LBrace
    #|  #loom.trivia
    #|  Whitespace
    #|  #loom.error
    #|  Error
    #|  #loom.eof
    #|  EOF
    #|}
  let annotated = parse_annotations(src).unwrap()
  let te = annotated.token_enum.unwrap()
  let out = emit_token_impls(te)
  assert_true(
    out.contains("pub impl @loom.TokenKinds for Token with eof() {\n  EOF\n}"),
  )
  assert_true(
    out.contains(
      "pub impl @loom.TokenKinds for Token with error() {\n  Error\n}",
    ),
  )
  assert_true(!out.contains("ToRawKind"))
  assert_true(!out.contains("trivia()"))
  assert_true(!out.contains("with fn "))
}

///|
test "parse_annotations rejects payload Error(String)" {
  let src =
    #|#loom.token
    #|pub(all) enum Token {
    #|  #loom.error
    #|  Error(String)
    #|  #loom.eof
    #|  EOF
    #|}
  match parse_annotations(src) {
    Err(msg) => assert_true(msg.contains("must not have constructor arguments"))
    Ok(_) => abort("expected #loom.error payload to be rejected")
  }
}

///|
test "emit_syntax_kind emits @loom.SyntaxKinds when root and error exist" {
  let src =
    #|#loom.token
    #|pub(all) enum Token {
    #|  #loom.punct("{")
    #|  LBrace
    #|  #loom.trivia
    #|  Whitespace
    #|  #loom.error
    #|  Error
    #|  #loom.eof
    #|  EOF
    #|}
    #|
    #|#loom.term
    #|pub(all) enum Term {
    #|  #loom.root
    #|  Root
    #|  #loom.errornode
    #|  ErrorNode
    #|}
  let annotated = parse_annotations(src).unwrap()
  let te = annotated.token_enum.unwrap()
  let registry = RawKindRegistry()
  let build = build_kinds(te, registry, annotated.term_enum).unwrap()
  let out = emit_syntax_kind(
    build.kinds,
    build.term_kinds,
    build.trivia_set,
    build.error_set,
    build.root_node_name,
    build.error_node_name,
    [],
  )
  assert_true(
    out.contains(
      "pub impl @loom.SyntaxKinds for SyntaxKind with root() {\n  Root\n}",
    ),
  )
  assert_true(
    out.contains(
      "pub impl @loom.SyntaxKinds for SyntaxKind with error() {\n  ErrorNode\n}",
    ),
  )
  assert_true(
    out.contains(
      "pub impl @loom.SyntaxKinds for SyntaxKind with error_kinds() {\n  [ErrorNode, ErrorToken]\n}",
    ),
  )
  assert_true(
    out.contains(
      "pub impl @loom.SyntaxKinds for SyntaxKind with trivia_kinds() {\n  [WhitespaceToken]\n}",
    ),
  )
  assert_true(!out.contains("@seam.IsTrivia"))
  assert_true(!out.contains("@seam.IsError"))
  assert_true(
    out.contains(
      "pub fn SyntaxKind::all_kinds() -> ReadOnlyArray[SyntaxKind] {\n",
    ),
  )
  assert_true(out.contains("    LBraceToken,\n"))
  assert_true(out.contains("    Root,\n"))
  assert_true(!out.contains("with fn "))
}
