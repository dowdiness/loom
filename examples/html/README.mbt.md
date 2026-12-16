# `dowdiness/html`

Simplified HTML parser example for [`dowdiness/loom`](../../core/loom/).

Designed to evaluate loomgen's real-world utility for language grammars.
Loomgen handles ~28% of the implementation (enum boilerplate, classifiers, and spec factory);
the remaining ~59% is hand-written Native rules (lexer, grammar adapter, and tree construction).

## Scope

**This is a simplified tree builder, not a full HTML5 spec parser.**

Correctly handles:
- Void elements (`<br>`, `<img>`, `<input>`, etc.)
- Raw text elements (`<script>`, `<style>`)
- Nested elements with matching close tags
- Self-closing tags (`<br/>`)
- Comments (`<!-- ... -->`) and doctypes (`<!DOCTYPE html>`)
- Attribute values (double and single quoted)

Out of scope:
- Optional closing tags (HTML5 foster parenting)
- Implied elements (`<table>` → `<tbody>` insertion)
- Namespace handling (SVG, MathML)
- Entity references (`&amp;`, `&#123;`)
- Attribute value entity resolution
- Unquoted attribute values

## Public API

```mbt nocheck
// ── Grammar ───────────────────────────────────────────────────────────────────

pub let html_grammar : @loom.Grammar[@token.Token, @syntax.SyntaxKind, Unit]

// ── Parsing ────────────────────────────────────────────────────────────────────

pub fn parse_cst(@diagnostic.SourceId, String) -> (@seam.CstNode, @core.DiagnosticSet)
  raise @core.LexError

// ── Lexing ─────────────────────────────────────────────────────────────────────

pub fn lex(@diagnostic.SourceId, String) -> @core.LexResult[@token.Token]
```

Full signatures: [`pkg.generated.mbti`](pkg.generated.mbti).

`SourceId` is a stable identity supplied by the caller for the logical source.
It is separate from both source text and diagnostic-producer identity.

## Quick Start

```mbt check
///|
test "parse a simple HTML document" {
  let source_id = @diagnostic.SourceId("html-readme-simple-document")
  let (tree, _) = @html.parse_cst(source_id, "<p>hello</p>")
  inspect(@syntax.SyntaxKind::from_raw(tree.kind()), content="RootNode")
}

///|
test "parse nested elements with diagnostics" {
  let source_id = @diagnostic.SourceId("html-readme-nested-elements")
  let (_, diagnostics) = @html.parse_cst(
    source_id, "<ul><li>a</li><li>b</li></ul>",
  )
  inspect(diagnostics.length(), content="0")
}

///|
test "parse void element" {
  let source_id = @diagnostic.SourceId("html-readme-void-element")
  let (_, diagnostics) = @html.parse_cst(source_id, "<br>")
  inspect(diagnostics.length(), content="0")
}

///|
test "report mismatched close tag" {
  let source_id = @diagnostic.SourceId("html-readme-mismatched-close")
  let (_, diagnostics) = @html.parse_cst(source_id, "<div></span>")
  inspect(diagnostics.length() >= 1, content="true")
}

///|
test "report unclosed element" {
  let source_id = @diagnostic.SourceId("html-readme-unclosed-element")
  let (_, diagnostics) = @html.parse_cst(source_id, "<div><p>text")
  inspect(diagnostics.length() >= 1, content="true")
}
```

## Loomgen Evaluation

The example was built to measure how much of a real parser loomgen generates vs. what must be hand-written.

| Category | Lines | % | Files |
|----------|-------|---|-------|
| Loomgen annotations (input) | 135 | 12.97% | `token/token.mbt`, `meta/term_kind.mbt` |
| Loomgen generated | 291 | 27.95% | `spec.g.mbt`, `syntax/syntax_kind.mbt`, `syntax/element_props.g.mbt`, `token/token_impls.g.mbt`, `token/sync_point.g.mbt` |
| Hand-written native | 615 | 59.08% | `lexer.mbt`, `cst_parser.mbt`, `html_grammar_ir.mbt`, `grammar.mbt`, `html_spec.mbt` |
| **Total (non-test)** | **1041** | **100.00%** | |

**Key insight:** Loomgen eliminates mechanical boilerplate (enum raw-kind numbering, trait impls, spec factory construction) but the core parsing logic — tokenizer and tree construction — remains unavoidably hand-written Native rules.

### What Loomgen Does For You

- Generates `ToRawKind` / `FromRawKind` / `Show` / `IsTrivia` / `IsError` for both `Token` and `SyntaxKind` from `#loom.token` / `#loom.term` annotations
- Maintains raw-kind numbering consistency between token and syntax kinds
- Generates the `LanguageSpec` factory (`make_html_spec`) with correct trivia/error/root configuration
- Generates the canonical element classifier plus void/raw-text predicates from `#loom.tag`, `#loom.void`, and `#loom.rawtext`
- Re-numbers when variants are added or removed (proven by [SelfClose removal commit](https://github.com/dowdiness/loom/commit/faca0a9))

## Architecture

```
examples/html/
├── moon.mod                        # package manifest
├── moon.pkg                        # root package imports
├── meta/
│   └── term_kind.mbt               # #loom.term enum (loomgen input)
├── token/
│   ├── moon.pkg
│   ├── token.mbt                   # #loom.token enum (loomgen input)
│   ├── sync_point.g.mbt            # generated sync-point predicate (loomgen output)
│   └── token_impls.g.mbt           # generated trait impls (loomgen output)
├── syntax/
│   ├── moon.pkg
│   ├── syntax_kind.mbt             # generated SyntaxKind (loomgen output)
│   └── element_props.g.mbt         # generated element classifier/predicates
├── spec.g.mbt                      # generated make_html_spec factory
├── lexer.mbt                       # hand-written peek/advance tokenizer
├── cst_parser.mbt                  # hand-written recursive descent parser
├── grammar.mbt                     # Grammar::new wiring
├── html_spec.mbt                   # LanguageSpec construction
├── html_grammar_ir.mbt             # hand-written GrammarIr and HTML adapter
├── lexer_test.mbt                  # lexer regression tests
└── parser_test.mbt                 # parser regression tests
```

### Design Decisions

- **Coarse tag tokens:** `OpenTag(String)` emits the entire `<tag attr=val>` construct as a single token. This simplifies the lexer at the cost of incremental reuse granularity (attribute changes re-lex the whole tag).
- **Peek/advance lexer:** HTML tags span multiple characters, so the view-based pattern matching used by the JSON example doesn't apply. The lexer uses `LexCursor::peek()` / `LexCursor::advance_char()` for character-level tokenization.
- **Sub-package split:** `Token` and `SyntaxKind` live in `token/` and `syntax/` sub-packages to leverage loomgen's `token_impls.g.mbt` generation. The enum is `pub(all)` so constructors are accessible from the parent package.
- **No fold node:** `fold_node=(_node, _recurse) => ()` since this example only produces CST, not an AST.

## Regenerating Generated Files

After modifying `token/token.mbt` or `meta/term_kind.mbt`:

```bash
# Step 1: Freshly generate syntax_kind.mbt, element_props.g.mbt,
# sync_point.g.mbt, and token_impls.g.mbt
moon run loomgen --target native -- \
  examples/html/token/token.mbt \
  --term examples/html/meta/term_kind.mbt \
  --seed examples/html/syntax/syntax_kind.mbt \
  /tmp/ht-token /tmp/ht-syntax
cp /tmp/ht-syntax/syntax_kind.mbt examples/html/syntax/
cp /tmp/ht-syntax/element_props.g.mbt examples/html/syntax/
cp /tmp/ht-token/token_impls.g.mbt examples/html/token/
cp /tmp/ht-token/sync_point.g.mbt examples/html/token/

# Step 2: Regenerate spec.g.mbt with seed
moon run loomgen --target native -- \
  --seed examples/html/syntax/syntax_kind.mbt --skip-syntax \
  --spec examples/html/spec.g.mbt \
  --language html \
  --syntax-type SyntaxKind \
  --token-qual @token --syntax-qual @syntax \
  examples/html/token/token.mbt \
  --term examples/html/meta/term_kind.mbt \
  /tmp/ht-spec-token /tmp/ht-spec-syntax

# Step 3: Regenerate interfaces and verify
moon info
git diff -- examples/html/pkg.generated.mbti \
  examples/html/token/pkg.generated.mbti \
  examples/html/syntax/pkg.generated.mbti
moon check examples/html
moon test examples/html/lexer_test.mbt examples/html/parser_test.mbt
```


## Known Issues

- **Parser-driven lex mode switching remains out of scope for this simplified
  HTML example.** The current mode-aware lexer handles raw-text `<script>` and
  `<style>` content, with parser tests covering that behavior.

  Parser-driven mode switching is not exposed through `ParserContext`. Use
  `ModeLexer`/`ModeRelexFactory` for persistent lexer-decided modes, as in the
  [mode-aware Markdown example](../../grammars/markdown/); use the explicit goal-query
  interfaces in [GoalTokenSource](../../docs/architecture/goal-token-source.md)
  when the parser must choose a lexical goal per query.

## See Also

- [`examples/json`](../../grammars/json/) — step-based prefix lexer, block reparse spec
- [`examples/lambda`](../../grammars/lambda/) — reference grammar with typed SyntaxNode views
- [`examples/markdown`](../../grammars/markdown/) — mode-aware lexing via `ModeLexer`
- [`loomgen`](../../tools/loomgen/) — the code generator used by this example
- [`docs/api/choosing-a-parser.md`](../../docs/api/choosing-a-parser.md) — parser selection guide
