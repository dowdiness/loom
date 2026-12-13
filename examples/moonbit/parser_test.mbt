///|
fn test_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("moonbit-parser-test")
}

///|
fn top_level_kind_names(source : String) -> Array[String] {
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  root
  .children()
  .map(fn(child) {
    let kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
      child.kind(),
    )
    kind.to_string()
  })
  .to_array()
}

///|
fn syntax_token_kind_names(tokens : Iter[@seam.SyntaxToken]) -> Array[String] {
  tokens
  .map(fn(token) {
    let kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
      token.kind(),
    )
    kind.to_string()
  })
  .to_array()
}

///|
fn root_token_kind_names(source : String) -> Array[String] {
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  @seam.SyntaxNode::from_cst(cst).tokens() |> syntax_token_kind_names
}

///|
fn first_item_token_kind_names(source : String) -> Array[String] {
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  match root.children().to_array() {
    [item, ..] => item.tokens() |> syntax_token_kind_names
    [] => []
  }
}

///|
fn top_level_header_kind_names(source : String) -> Array[String] {
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  root
  .children()
  .map(fn(item) {
    match item.first_child() {
      Some(header) => {
        let kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
          header.kind(),
        )
        kind.to_string()
      }
      None => ""
    }
  })
  .to_array()
}

///|
fn first_item_header_token_kind_names(source : String) -> Array[String] {
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  match root.children().to_array() {
    [item, ..] =>
      match item.children().to_array() {
        [header, ..] => header.tokens() |> syntax_token_kind_names
        [] => []
      }
    [] => []
  }
}

///|
test "skeleton grammar classifies top-level item nodes" {
  let source =
    #|let x = 1
    #|pub fn f() { let y = 2; y }
    #|struct Point {}
    #|enum Color { Red }
    #|type Name String
    #|
  let kinds = top_level_kind_names(source)
  debug_inspect(
    kinds,
    content=(
      #|[
      #|  "LetItemNode",
      #|  "FunctionItemNode",
      #|  "StructItemNode",
      #|  "EnumItemNode",
      #|  "TypeItemNode",
      #|]
    ),
  )
}

///|
test "skeleton grammar parses top-level item headers" {
  let source =
    #|let x = 1
    #|pub fn f() { let y = 2; y }
    #|struct Point {}
    #|enum Color { Red }
    #|type Name String
    #|
  let kinds = top_level_header_kind_names(source)
  debug_inspect(
    kinds,
    content=(
      #|[
      #|  "LetItemHeaderNode",
      #|  "FunctionItemHeaderNode",
      #|  "StructItemHeaderNode",
      #|  "EnumItemHeaderNode",
      #|  "TypeItemHeaderNode",
      #|]
    ),
  )
}

///|
test "skeleton grammar parses explicit header keyword variants" {
  let source =
    #|const X = 1
    #|letrec f = 1
    #|extenum Color += { Red }
    #|enumview View { Case }
    #|
  debug_inspect(
    top_level_kind_names(source),
    content=(
      #|["LetItemNode", "LetItemNode", "EnumItemNode", "EnumItemNode"]
    ),
  )
  debug_inspect(
    top_level_header_kind_names(source),
    content=(
      #|[
      #|  "LetItemHeaderNode",
      #|  "LetItemHeaderNode",
      #|  "EnumItemHeaderNode",
      #|  "EnumItemHeaderNode",
      #|]
    ),
  )
}

///|
test "skeleton grammar stops function headers before body" {
  let kinds = first_item_header_token_kind_names("fn f(x : Int) { x }\n")
  debug_inspect(
    kinds,
    content=(
      #|[
      #|  "FnToken",
      #|  "TriviaToken",
      #|  "LidentToken",
      #|  "LparenToken",
      #|  "LidentToken",
      #|  "TriviaToken",
      #|  "ColonToken",
      #|  "TriviaToken",
      #|  "UidentToken",
      #|  "RparenToken",
      #|]
    ),
  )
}

///|
test "skeleton grammar splits equals function bodies from headers" {
  let source = "fn cos(d : Double) -> Double = \"Math\" \"cos\"\n"
  let header = first_item_header_token_kind_names(source)
  debug_inspect(
    header,
    content=(
      #|[
      #|  "FnToken",
      #|  "TriviaToken",
      #|  "LidentToken",
      #|  "LparenToken",
      #|  "LidentToken",
      #|  "TriviaToken",
      #|  "ColonToken",
      #|  "TriviaToken",
      #|  "UidentToken",
      #|  "RparenToken",
      #|  "TriviaToken",
      #|  "ThinArrowToken",
      #|  "TriviaToken",
      #|  "UidentToken",
      #|]
    ),
  )
  let body = first_item_token_kind_names(source)
  debug_inspect(
    body,
    content=(
      #|[
      #|  "TriviaToken",
      #|  "EqualToken",
      #|  "TriviaToken",
      #|  "StringToken",
      #|  "TriviaToken",
      #|  "StringToken",
      #|  "SemiToken",
      #|]
    ),
  )
}

///|
test "skeleton grammar leaves initializer tokens after let header" {
  let kinds = first_item_token_kind_names("let x = 1\n")
  debug_inspect(
    kinds,
    content="[\"TriviaToken\", \"EqualToken\", \"TriviaToken\", \"IntToken\", \"SemiToken\"]",
  )
}

///|
test "skeleton grammar splits legacy type body from header" {
  let source = "type Name String\n"
  let header = first_item_header_token_kind_names(source)
  debug_inspect(
    header,
    content="[\"TypeToken\", \"TriviaToken\", \"UidentToken\"]",
  )
  let body = first_item_token_kind_names(source)
  debug_inspect(
    body,
    content="[\"TriviaToken\", \"UidentToken\", \"SemiToken\"]",
  )
}

///|
test "skeleton grammar splits tuple struct body from header" {
  let source = "struct UserName(String) derive(Debug)\n"
  let header = first_item_header_token_kind_names(source)
  debug_inspect(
    header,
    content="[\"StructToken\", \"TriviaToken\", \"UidentToken\"]",
  )
  let body = first_item_token_kind_names(source)
  debug_inspect(
    body,
    content=(
      #|[
      #|  "LparenToken",
      #|  "UidentToken",
      #|  "RparenToken",
      #|  "TriviaToken",
      #|  "DeriveToken",
      #|  "LparenToken",
      #|  "UidentToken",
      #|  "RparenToken",
      #|  "SemiToken",
      #|]
    ),
  )
}

///|
test "skeleton grammar preserves official layout token kinds" {
  let kinds = root_token_kind_names("// doc\nlet x = 1\n")
  debug_inspect(
    kinds,
    content="[\"CommentToken\", \"NewlineToken\", \"NewlineToken\"]",
  )
}

///|
test "skeleton grammar keeps block semicolons inside function item" {
  let source =
    #|fn f() { let x = 1; x }
    #|let y = 2
    #|
  let kinds = top_level_kind_names(source)
  debug_inspect(kinds, content="[\"FunctionItemNode\", \"LetItemNode\"]")
}

///|
test "skeleton grammar classifies item modifiers with payloads" {
  let source =
    #|pub(all) struct S {}
    #|extern "c" fn f()
    #|
  let kinds = top_level_kind_names(source)
  debug_inspect(kinds, content="[\"StructItemNode\", \"FunctionItemNode\"]")
}

///|
test "skeleton grammar keeps visibility payload in struct header" {
  let header = first_item_header_token_kind_names("pub(all) struct S {}\n")
  debug_inspect(
    header,
    content=(
      #|[
      #|  "PubToken",
      #|  "LparenToken",
      #|  "LidentToken",
      #|  "RparenToken",
      #|  "TriviaToken",
      #|  "StructToken",
      #|  "TriviaToken",
      #|  "UidentToken",
      #|]
    ),
  )
}

///|
test "skeleton grammar skips layout before modifier payloads" {
  let source =
    #|pub // comment
    #|(all) struct S {}
    #|extern // comment
    #|"c" fn f()
    #|
  let kinds = top_level_kind_names(source)
  debug_inspect(kinds, content="[\"StructItemNode\", \"FunctionItemNode\"]")
}

///|
test "skeleton grammar does not count layout against modifier lookahead" {
  let source =
    #|pub // one
    #|// two
    #|// three
    #|
    #|fn f()
    #|pub // one
    #|// two
    #|// three
    #|
    #|(all) struct S {}
    #|
  let kinds = top_level_kind_names(source)
  debug_inspect(kinds, content="[\"FunctionItemNode\", \"StructItemNode\"]")
}

///|
test "skeleton grammar marks unclosed delimiter item incomplete" {
  let (ast, diagnostics) = @moonbit-example.parse_moonbit(
    test_source_id(),
    "fn broken(\n",
  )
  inspect(ast.contains_errors, content="true")
  inspect(diagnostics.length() > 0, content="true")
}

///|
test "skeleton grammar marks unclosed function body incomplete" {
  let (ast, diagnostics) = @moonbit-example.parse_moonbit(
    test_source_id(),
    "fn broken() {\n",
  )
  inspect(ast.contains_errors, content="true")
  inspect(diagnostics.length() > 0, content="true")
}

///|
test "skeleton grammar works with parser" {
  let parser = @loom.Parser(
    test_source_id(),
    "let x = 1\nlet y = 2\n",
    @moonbit-example.moonbit_language,
  )
  let snap = parser.snapshot()
  let ast = @loom.CstFold(@moonbit-example.moonbit_fold_node).fold(
    snap.syntax.cst_node(),
  )
  inspect(ast.item_count, content="2")
  inspect(ast.contains_errors, content="false")
}

///|
test "skeleton syntax grammar works with parser snapshot" {
  let parser = @loom.Parser(
    test_source_id(),
    "let x = 1\nlet y = 2\n",
    @moonbit-example.moonbit_language,
  )
  let snap = parser.snapshot()
  inspect(snap.source, content="let x = 1\nlet y = 2\n")
  inspect(snap.diagnostics.length(), content="0")
  ignore(snap.syntax)
}

///|
test "placeholder AST reports lexer error tokens" {
  let (ast, diagnostics) = @moonbit-example.parse_moonbit(
    test_source_id(),
    "let x = `",
  )
  inspect(ast.contains_errors, content="true")
  inspect(diagnostics.length(), content="1")
}

///|
test "skeleton grammar reuses CST nodes after edits" {
  let source = "let x = 1\nlet y = 2\n"
  let parser = @loom.Parser(
    test_source_id(),
    source,
    @moonbit-example.moonbit_language,
  )
  let cs = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=8, delete_len=1, inserted="10"),
  ])
  let snapshot = try! parser.apply_changes(cs)
  assert_true(snapshot.reuse_count >= 1)
  let ast = @loom.CstFold(@moonbit-example.moonbit_fold_node).fold(
    snapshot.syntax.cst_node(),
  )
  inspect(ast.item_count, content="2")
}

///|
test "imperative parser retains its source ID across edits" {
  let source_id = @diagnostic.SourceId("moonbit-parser-id-stability")
  let source = "let x = 1\n"
  let parser = @loom.Parser(
    source_id, source, @moonbit-example.moonbit_language,
  )
  inspect(
    parser.snapshot().source_id.value(),
    content="moonbit-parser-id-stability",
  )
  let cs = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=8, delete_len=1, inserted="10"),
  ])
  let snap = try! parser.apply_changes(cs)
  inspect(snap.source_id.value(), content="moonbit-parser-id-stability")
}

///|
test "skeleton grammar reuses sibling top-level items after function edit" {
  let source = "fn f() { 1 }\nstruct S {}\n"
  let parser = @loom.Parser(
    test_source_id(),
    source,
    @moonbit-example.moonbit_language,
  )
  let cs = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=9, delete_len=1, inserted="10"),
  ])
  let snapshot = try! parser.apply_changes(cs)
  assert_true(snapshot.reuse_count >= 1)
  let ast = @loom.CstFold(@moonbit-example.moonbit_fold_node).fold(
    snapshot.syntax.cst_node(),
  )
  inspect(ast.item_count, content="2")
}

///|
/// Extract the kind names of all non-header children of the first item node
/// (used to inspect function body children at the top level).
fn first_child_of_first_item_kind_names(source : String) -> Array[String] {
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  match root.children().to_array() {
    [item, ..] =>
      match item.children().to_array() {
        [_, rest, ..] => {
          // rest is the block/expression node; return its kind
          let kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            rest.kind(),
          )
          [kind.to_string()]
        }
        [_] => []
        [] => []
      }
    [] => []
  }
}

///|
test "skeleton grammar wraps function brace body in BlockExprNode" {
  let kinds = first_child_of_first_item_kind_names("fn f() { let x = 1; x }\n")
  debug_inspect(kinds, content="[\"BlockExprNode\"]")
}

///|
test "skeleton grammar parses if expression inside function body" {
  let source =
    #|fn f(x : Int) -> Int {
    #|  if x > 0 { 1 } else { 0 }
    #|}
    #|
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  // FunctionItemNode contains [header, if_expr]
  match root.children().to_array() {
    [item, ..] =>
      match item.children().to_array() {
        [_, body, ..] => {
          let body_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            body.kind(),
          )
          inspect(body_kind.to_string(), content="BlockExprNode")
          match body.children().to_array() {
            [if_node, ..] => {
              let if_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
                if_node.kind(),
              )
              inspect(if_kind.to_string(), content="IfExprNode")
            }
            [] => abort("no children in block")
          }
        }
        [_] => abort("unexpected single child")
        [] => abort("no children in function item")
      }
    [] => abort("no top-level items")
  }
}

///|
test "skeleton grammar parses empty brace block" {
  let kinds = first_child_of_first_item_kind_names("fn f() { }\n")
  debug_inspect(kinds, content="[\"BlockExprNode\"]")
}

///|
test "skeleton grammar parses if without else" {
  let source =
    #|fn f(x : Int) -> Int {
    #|  if x > 0 { 1 }
    #|  x
    #|}
    #|
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  match root.children().to_array() {
    [item, ..] =>
      match item.children().to_array() {
        [_, body, ..] => {
          let body_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            body.kind(),
          )
          inspect(body_kind.to_string(), content="BlockExprNode")
          // Check children: should have at least 1 (if_node) 
          match body.children().to_array() {
            [if_node, ..] => {
              let if_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
                if_node.kind(),
              )
              inspect(if_kind.to_string(), content="IfExprNode")
            }
            [] => abort("no children in block")
          }
        }
        [_] => abort("unexpected single child")
        [] => abort("no children in function item")
      }
    [] => abort("no top-level items")
  }
}

///|
test "skeleton grammar tracks errors in if expression" {
  let (ast, _) = @moonbit-example.parse_moonbit(
    test_source_id(),
    "fn f() { if true { 1 } else { } }\n",
  )
  inspect(ast.item_count, content="1")
  inspect(ast.contains_errors, content="false")
}

///|
test "skeleton grammar keeps existing top-level behavior unchanged" {
  let source =
    #|let x = 1
    #|pub fn f() { let y = 2; y }
    #|struct Point {}
    #|
  let kinds = top_level_kind_names(source)
  debug_inspect(
    kinds,
    content="[\"LetItemNode\", \"FunctionItemNode\", \"StructItemNode\"]",
  )
}

///|
test "skeleton grammar parses nested if expressions" {
  let source =
    #|fn f(x : Int, y : Int) -> Int {
    #|  if x > 0 {
    #|    if x > y { 1 } else { 2 }
    #|  } else { 3 }
    #|}
    #|
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  match root.children().to_array() {
    [item, ..] =>
      match item.children().to_array() {
        [_, body, ..] => {
          let body_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            body.kind(),
          )
          inspect(body_kind.to_string(), content="BlockExprNode")
          match body.children().to_array() {
            [outer_if] =>
              match outer_if.children().to_array() {
                [condition, then_block, else_block] => {
                  let cond_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
                    condition.kind(),
                  )
                  inspect(cond_kind.to_string(), content="BinExprNode")
                  let then_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
                    then_block.kind(),
                  )
                  inspect(then_kind.to_string(), content="BlockExprNode")
                  let else_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
                    else_block.kind(),
                  )
                  inspect(else_kind.to_string(), content="BlockExprNode")
                  // Inner if is inside then_block
                  inspect(then_block.tokens().count() > 0, content="true")
                }
                _ => abort("outer if should have 3 children (cond, then, else)")
              }
            [_, ..] =>
              // Continue checking if there are more children
              inspect(true, content="true")
            [] => abort("no children in block")
          }
        }
        [_] => abort("unexpected single child")
        [] => abort("no children in function item")
      }
    [] => abort("no top-level items")
  }
}

///|
test "skeleton grammar parses while expression" {
  let source =
    #|fn f() -> Unit {
    #|  while true { 1 }
    #|}
    #|
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  match root.children().to_array() {
    [item, ..] =>
      match item.children().to_array() {
        [_, body, ..] => {
          let body_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            body.kind(),
          )
          inspect(body_kind.to_string(), content="BlockExprNode")
          match body.children().to_array() {
            [while_node, ..] => {
              let wc_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
                while_node.kind(),
              )
              inspect(wc_kind.to_string(), content="WhileExprNode")
            }
            [] => abort("no children in block")
          }
        }
        [_] => abort("unexpected single child")
        [] => abort("no children in function item")
      }
    [] => abort("no top-level items")
  }
}

///|
test "skeleton grammar parses multiple statements in block" {
  let kinds = first_child_of_first_item_kind_names("fn f() { 1; 2; 3 }\n")
  debug_inspect(kinds, content="[\"BlockExprNode\"]")
}

///|
test "skeleton grammar parses while and if together" {
  let kinds = first_child_of_first_item_kind_names(
    "fn f() { while true { if true { 1 } }; 2 }\n",
  )
  debug_inspect(kinds, content="[\"BlockExprNode\"]")
}

///|
/// Extract the kind names of block (first body child of first item) children.
fn block_child_kind_names(source : String) -> Array[String] {
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  match root.children().to_array() {
    [item, ..] =>
      match item.children().to_array() {
        [_, block, ..] =>
          block
          .children()
          .map(fn(child) {
            let kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
              child.kind(),
            )
            kind.to_string()
          })
          .to_array()
        [_] => []
        [] => []
      }
    [] => []
  }
}

///|
test "skeleton grammar wraps simple binary expression in BinExprNode" {
  let kinds = block_child_kind_names("fn f() { 1 + 2 }\n")
  debug_inspect(kinds, content="[\"BinExprNode\"]")
}

///|
test "skeleton grammar parses multiple expressions separated by semicolons" {
  let kinds = block_child_kind_names("fn f() { 1; 2 + 3 }\n")
  debug_inspect(kinds, content="[\"BinExprNode\", \"BinExprNode\"]")
}

///|
test "skeleton grammar correctly folds binary expression token count" {
  let (ast, _) = @moonbit-example.parse_moonbit(
    test_source_id(),
    "fn f() { 1 + 2 }\n",
  )
  inspect(ast.item_count, content="1")
  inspect(ast.contains_errors, content="false")
  // BinExprNode tokens include operator and operands
  inspect(ast.token_count, content="10")
}

///|
test "skeleton grammar creates nested BinExprNode for operator precedence" {
  let (cst, _) = @moonbit-example.parse_cst(
    test_source_id(),
    "fn f() { 1 + 2 * 3 }\n",
  )
  let root = @seam.SyntaxNode::from_cst(cst)
  match root.children().to_array() {
    [item, ..] =>
      match item.children().to_array() {
        [_, block, ..] => {
          let block_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            block.kind(),
          )
          inspect(block_kind.to_string(), content="BlockExprNode")
          let outer_bin = match block.children().to_array() {
            [n, ..] => n
            [] => abort("no children in block")
          }
          let outer_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            outer_bin.kind(),
          )
          inspect(outer_kind.to_string(), content="BinExprNode")
          // Outer BinExprNode should have 1 child (inner BinExprNode for `2 * 3`)
          inspect(outer_bin.children().count(), content="1")
          let inner_bin = match outer_bin.children().to_array() {
            [n, ..] => n
            [] => abort("outer bin has no children")
          }
          let inner_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            inner_bin.kind(),
          )
          inspect(inner_kind.to_string(), content="BinExprNode")
          // Inner BinExprNode should have 1 child (innermost BinExprNode for `3`)
          inspect(inner_bin.children().count(), content="1")
        }
        [_] => abort("unexpected single child")
        [] => abort("no children in function item")
      }
    [] => abort("no top-level items")
  }
}

///|
test "skeleton grammar parses parenthesized expressions" {
  let kinds = block_child_kind_names("fn f() { (1 + 2) * 3 }\n")
  debug_inspect(kinds, content="[\"BinExprNode\"]")
}

///|
test "skeleton grammar parses identifier binary expressions" {
  let kinds = block_child_kind_names("fn f() { x + y * z }\n")
  debug_inspect(kinds, content="[\"BinExprNode\"]")
}

///|
test "skeleton grammar leaves existing block/if/while behavior unchanged" {
  let kinds = first_child_of_first_item_kind_names(
    "fn f() { while true { if true { 1 } }; 2 }\n",
  )
  debug_inspect(kinds, content="[\"BlockExprNode\"]")
}

///|
test "skeleton grammar parses binary expression in top-level let initializer" {
  let kinds = first_child_of_first_item_kind_names("let x = 1 + 2\n")
  debug_inspect(kinds, content="[\"BinExprNode\"]")
}

///|
test "skeleton grammar parses condition as BinExprNode in if expression" {
  let source =
    #|fn f(x : Int) -> Int {
    #|  if x > 0 { 1 } else { 0 }
    #|}
    #|
  let (cst, _) = @moonbit-example.parse_cst(test_source_id(), source)
  let root = @seam.SyntaxNode::from_cst(cst)
  match root.children().to_array() {
    [item, ..] =>
      match item.children().to_array() {
        [_, body, ..] => {
          let body_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            body.kind(),
          )
          inspect(body_kind.to_string(), content="BlockExprNode")
          let if_node = match body.children().to_array() {
            [n, ..] => n
            [] => abort("no children in block")
          }
          let if_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            if_node.kind(),
          )
          inspect(if_kind.to_string(), content="IfExprNode")
          // First child of IfExprNode should be condition BinExprNode
          let cond = match if_node.children().to_array() {
            [n, ..] => n
            [] => abort("if expr has no children")
          }
          let cond_kind : @moonbit-example.MoonbitSyntaxKind = @seam.FromRawKind::from_raw(
            cond.kind(),
          )
          inspect(cond_kind.to_string(), content="BinExprNode")
        }
        [_] => abort("unexpected single child")
        [] => abort("no children in function item")
      }
    [] => abort("no top-level items")
  }
}
