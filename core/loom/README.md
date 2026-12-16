# dowdiness/loom

Generic incremental parser framework for MoonBit.

`loom` turns `Grammar[T, K, Ast]` or `SyntaxGrammar[T, K]` values into
incremental parsers that give you edit-aware lexing, a lossless green tree
(CST), validated CST subtree reuse at grammar boundaries, error recovery, and
reactive pipelines published as [`@incr`](../../vendor/incr) input / derived cells.

> **Status:** framework stable. See [../../ROADMAP.md](../../ROADMAP.md) for
> in-flight work.

## Install

Add to your `moon.mod.json`:

```json
{
  "deps": {
    "dowdiness/loom": "0.1.0",
    "dowdiness/seam": "0.1.0",
    "dowdiness/incr": "0.1.0"
  }
}
```

`seam` owns the CST types and `incr` is the reactive runtime `loom`
publishes into. All three ship together.

## Quick Start

```mbt nocheck
// Any grammar value works — the lambda example is a complete reference
// implementation of Grammar[T, K, Ast].
let source_id = @loom.SourceId("quick-start-document")
let parser = @loom.new_parser(
  source_id,
  "λx.x + 1",
  @lambda.lambda_grammar,
)

// Read the parsed AST outside the reactive graph.
let term = parser.ast().read_or_abort()

// Whole-source reset (simplest update path):
parser.set_source("λx.x + 2")

// Edit-driven update: TokenBuffer splice + validated CST subtree reuse.
let edit = @loom.Edit::new(0, 0, 1)          // start, old_len, new_len
parser.apply_edit(edit, " λx.x + 2")

// One atomic editor-neutral transition in original-source UTF-16 coordinates.
// `new_source` is authoritative; the ChangeSet must reproduce it exactly.
parser.apply_changes(changes, new_source)

// Diagnostics are published as a reactive cell.
let diagnostics = parser.diagnostics().read_or_abort()
```

For CST/diagnostics-only integrations, use `SyntaxGrammar` and
`new_syntax_parser`:

```mbt nocheck
let source_id = @loom.SourceId("syntax-only-document")
let parser = @loom.new_syntax_parser(source_id, source, syntax_grammar)
let syntax = parser.syntax_tree().read_or_abort()
let diagnostics = parser.diagnostics().read_or_abort()
```

Allocate or receive a `SourceId` at the document/provider boundary and keep it
stable across edits to that source. Do not derive it from the source text or a
diagnostic message. `DiagnosticOrigin` identifies the producer (for example,
the parser or lexer); it is not a source-file identity. Diagnostic locations
are styled labels whose `SourceSpan` pairs a source ID with a half-open UTF-16
code-unit range. Diagnostics do not own source text; the caller's source
resolver supplies a `SourceSnapshot` for the matching source ID. The portable
value, rendering, and fix APIs are defined by the standalone
[`dowdiness/diagnostic`](../../libs/diagnostic/core/) module and re-exported by Loom.

See [`grammars/lambda`](../../grammars/lambda/) for the full grammar used above.
For smaller references, see [`grammars/json`](../../grammars/json/),
[`grammars/markdown`](../../grammars/markdown/), and
[`grammars/moonbit`](../../grammars/moonbit/).

## Public API (one import)

```mbt nocheck
// Consumers
@loom.Parser              // reactive parser handle with an AST view
@loom.SyntaxParser        // reactive CST/diagnostics handle, no AST required
@loom.SyntaxSnapshot      // source-id/source/syntax/diagnostics/reuse snapshot
@loom.ParserUpdateError   // recoverable ChangeSet/source mismatch
@loom.ImperativeParser    // lower-level edit-driven engine
@loom.new_parser          // build Parser[Ast] from a Grammar
@loom.new_syntax_parser   // build SyntaxParser from a SyntaxGrammar
@loom.new_imperative_parser
@loom.Edit                // edit descriptor (start, old_len, new_len)
@loom.Diagnostic
@loom.DiagnosticLabel
@loom.DiagnosticOrigin    // producer identity, distinct from SourceId
@loom.LabelStyle          // Primary or Secondary
@loom.SourceId            // stable source identity
@loom.SourceSpan          // SourceId + half-open UTF-16 TextRange

// Grammar authors
@loom.Grammar             // grammar description with AST fold
@loom.SyntaxGrammar       // grammar description without AST fold
@loom.LanguageSpec        // token-level hooks
@loom.LocatedToken        // external positioned lexer adapter input
@loom.ParserContext       // parse combinators
@loom.CstNode             // immutable green tree
@loom.SyntaxNode          // positioned CST view
@loom.AstView             // typed view trait
@loom.CstFold             // memoized CST → AST

// Authoring projection helpers
@loom.ProjectionIdentityBaseline
@loom.ProjectionIdentityTracker
@loom.ProjectionLeaf
@loom.StableProjectionLeaf
@loom.ProjectionStringIdAllocator
@loom.realign_projection_identities
@loom.realign_projection_items

// Test support
@loom.assert_incremental_edit_matches_full_parse
```

Full signatures: [`pkg.generated.mbti`](pkg.generated.mbti).

## Choosing a Parser

Use **`Parser[Ast]`** when callers need an AST view. Use **`SyntaxParser`**
when callers only need CST/diagnostics, or when the AST is not naturally `Eq`.
Both handles support `apply_edit`, validated atomic `apply_changes`, and
`set_source`. Both publish `@incr` cells that downstream `Derived` cells can
compose with.

Reach for `ImperativeParser` only when you do not need the reactive graph.

See [`docs/api/choosing-a-parser.md`](../../docs/api/choosing-a-parser.md)
for the full decision.

## Incremental-vs-Full Parse Tests

When a language example exercises an optimized incremental path, compare the
incremental result against a fresh full parse of the edited source. The shared
test helper checks both the CST and structured diagnostics, then returns the
incremental reuse count for optional optimization assertions:

```mbt nocheck
let reuse_count = @loom.assert_incremental_edit_matches_full_parse(
  source_id,
  "case label for failure messages",
  old_source,
  edit,
  new_source,
  my_syntax_grammar,
)
```

If you have an AST grammar, pass `my_grammar.to_syntax_grammar()` so the
helper stays focused on CST and diagnostics. Layer AST or rendered-output
assertions at the call site when a grammar exposes a useful semantic value. Use
reuse-count assertions only when the test is intentionally proving that a
specific optimized path fired, such as block reparse or sibling reuse. For
ordinary correctness tests, avoid asserting reuse counts: they are sensitive to
valid implementation changes in reuse thresholds, grammar boundaries, and
relexing strategy.

## Learn More

- [Docs index](../../docs/README.md) — navigation for everything below
- [Architecture overview](../../docs/architecture/overview.md) — layer
  diagram and design principles
- [ROADMAP](../../ROADMAP.md) — phase status and what is next

## License

Apache-2.0.
