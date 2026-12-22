# `dowdiness/lambda`

Concrete lambda-calculus implementation of [`dowdiness/loom`](../../core/loom/).
Serves as the reference grammar — any other language plugs in the same
way.

Two responsibilities: **grammar description** and **Term/DOT
visualization**.

## Public API

```mbt nocheck
// ── Grammar ───────────────────────────────────────────────────────────────────

pub let lambda_grammar : @loom.Grammar[@token.Token, @syntax.SyntaxKind, @ast.Term]
pub let lambda_grammar_no_threshold : @loom.Grammar[...]   // reuse size threshold disabled

// ── High-level parsing ────────────────────────────────────────────────────────

pub fn parse(@diagnostic.SourceId, String) -> @ast.Term raise
pub fn parse_cst(@diagnostic.SourceId, String) -> (@seam.CstNode, @diagnostic.DiagnosticSet) raise @lexer.LexError
pub fn new_imperative_parser(@diagnostic.SourceId, String) -> @incremental.ImperativeParser[@ast.Term]

// ── Visualization ─────────────────────────────────────────────────────────────

pub fn term_to_dot(@ast.Term) -> String
```

For the full signature list, see [`pkg.generated.mbti`](pkg.generated.mbti).

## Grammar

`lambda_grammar` is the single integration surface. Pass it to the
[`@loom`](../../core/loom/) factories to get an `ImperativeParser` or the
unified reactive `Parser[@ast.Term]`:

```mbt check
///|
test "grammar example: imperative parser" {
  let source_id = @diagnostic.SourceId("lambda-readme-imperative")
  let imp = @loom.Parser("42", @lambda.lambda_language, source_id~)
  let term = @lambda.syntax_node_to_term(imp.snapshot().syntax)
  inspect(@ast.print_term(term), content="42")
}

///|
test "grammar example: reactive parser + set_source" {
  let source_id = @diagnostic.SourceId("lambda-readme-reactive")
  let parser = @reactive.ReactiveParser(
    "1 + 2",
    @lambda.lambda_language,
    source_id~,
  )
  parser.replace_source("42")
  inspect(
    @ast.print_term(
      @lambda.syntax_node_to_term(parser.syntax_tree().read_or_abort()),
    ),
    content="42",
  )
}
```

`@loom.Language[T, K]` is the description any language provides —
`spec`, `lex`, and `fold_node`. The factories erase `T`/`K` internally, so
consumers only see `Ast`. Grammar authors never write vtable wiring
(`ImperativeLanguage`) by hand.

Lambda's `@lexer.lex` helper wraps the step lexer in a total `LexResult`
boundary. Invalid steps become error tokens plus structured lexer diagnostics;
strict `tokenize` remains available for low-level tests and batch consumers.

See [`core/loom/README.mbt.md`](../../core/loom/README.mbt.md) for the
full consumer-side flow, including `apply_changes`.

## Visualization

`term_to_dot` converts an `@ast.Term` to a Graphviz DOT string by
delegating to `@viz.to_dot`.

### Orphan rule — why `TermDotNode` exists

MoonBit requires that you own either the trait or the type to implement
it. `@viz.DotNode` is foreign (defined in `loom/viz`) and `@ast.Term` is
foreign (defined in `ast/`), so `lambda` cannot `impl DotNode for Term`
directly.

The fix: a private newtype wrapper in this package:

```mbt nocheck
priv struct TermDotNode {
  id : Int
  term : @ast.Term
  child_nodes : Array[TermDotNode]
  resolution : Resolution?
}
impl @viz.DotNode for TermDotNode with ...
```

`TermDotNode` is local, so the impl is legal. `term_to_dot` wraps and
unwraps transparently — callers always work with plain `@ast.Term`.

The same pattern applies whenever you need to bridge two foreign
packages. See [`libs/viz/README.mbt.md`](../../libs/viz/README.mbt.md) for the
`DotNode` trait contract.

## Roadmap

Grammar expansion plans and CRDT exploration live in
[ROADMAP.md](ROADMAP.md) alongside this README.

## Learn More

- [`core/loom/README.mbt.md`](../../core/loom/README.mbt.md) — consumer-side
  flow including `apply_changes`
- [Architecture overview](../../docs/architecture/overview.md) — layer
  diagram and design principles
- [`examples/json`](../json/) — step-based total lexing + `block_reparse_spec`
- [`examples/markdown`](../markdown/) — mode-aware lexing via
  `ModeLexer`
