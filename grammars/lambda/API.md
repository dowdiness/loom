# Public API Reference

Lambda calculus parser and core Loom 1.0 parser entry points — user-facing API for tokenizing, parsing, pretty printing, and error handling.

## 1. Parsing Functions

### `parse`

```moonbit
pub fn parse(@core.SourceId, String) -> Term raise ParseError
```

Parses an identified source string directly into a `Term` AST. Raises
`ParseError` if tokenization fails or the input contains syntax errors. The
simplest entry point when only the semantic AST is needed.

### `parse_term`

```moonbit
pub fn parse_term(
  @core.SourceId,
  String,
) -> (Term, @core.DiagnosticSet) raise
```

Parses a multi-expression source file — a sequence of top-level `let` value declarations or `fn` definitions optionally followed by a final expression — and converts to `Term`. Function parameters lower to nested `Lam` terms. Returns both the term and any parse diagnostics (does not raise on parse errors). Use this for file-level input.

```
fn id(x) { x }
fn const(x, y) { x }
```

### `parse_cst`

```moonbit
pub fn parse_cst(
  @core.SourceId,
  String,
) -> (@seam.CstNode, @core.DiagnosticSet) raise
```

Parses a string into an immutable `CstNode` tree — a lossless CST with
structural hashing — and returns its structured diagnostics. Parser recovery
produces error nodes instead of raising; lexical infrastructure failures may
raise `LexError`, and an internal CST metadata-domain mismatch propagates as a
catchable `Failure`. All whitespace is preserved as trivia nodes.

The `SourceId` passed to all parsing functions is caller-owned source identity.
Keep it stable across revisions of the same source and distinct across different
sources. It is not `DiagnosticOrigin`, which identifies the diagnostic
producer, and it must not be derived from text or diagnostic presentation.

Structured locations are carried by `DiagnosticLabel` values, not by a
source-less primary range. A label preserves its `Primary` or `Secondary`
`LabelStyle`, `SourceSpan`, and optional message. A `SourceSpan` combines a
`SourceId` with a validated half-open UTF-16 code-unit `TextRange`; one
diagnostic may therefore describe multiple sources. Diagnostic fields are
private, and collection accessors return defensive copies.

---

## 2. Tokenization

```moonbit
pub fn tokenize(String) -> Array[Token] raise @core.LexError
```

Converts an input string into an array of tokens. Records diagnostics in `@loom.DiagnosticSet` if the input contains invalid characters.

**Example:**

```moonbit
let tokens = tokenize("(x) => x + 1")
// [LeftParen, Identifier, RightParen, FatArrow, Identifier, Plus, Integer, EOF]
```

---

## 3. Pretty Printing

### `print_term`

```moonbit
pub fn print_term(Term) -> String
```

Converts a `Term` AST back into a human-readable string representation. May add extra parentheses for unambiguous output.

**Example:**

```moonbit
let source_id = @loom.SourceId("pretty-print-document")
let ast = parse(source_id, "(x) => x + 1")
let output = print_term(ast)
// "(x) => (x + 1)"
```

### `term_to_dot`

```moonbit
pub fn term_to_dot(Term) -> String
```

Renders a `Term` AST as a GraphViz DOT string. Produces the same format as `@loom/viz.to_dot` — same header/footer, node naming (`node0`, `node1`, …), and dark-theme attribute style. Useful for visualizing the semantic AST in tools like the web demo.

**Example:**

```moonbit
let source_id = @loom.SourceId("dot-document")
let term = parse(source_id, "(x) => x + 1")
let dot = term_to_dot(term)
// "digraph {\n  bgcolor=\"transparent\";\n  ..."
```

### `print_token`

```moonbit
pub fn print_token(Token) -> String
```

Converts a single token to its string representation. Useful in error messages.

### `print_tokens`

```moonbit
pub fn print_tokens(Array[Token]) -> String
```

Converts an array of tokens to a bracketed, comma-separated string.

---

## 4. Error Types

### `Term::Error`

Not a raised error — a `Term` variant returned when a CST error node is converted. Replaces the old `Term::Var("<error>")` sentinel.

```moonbit
pub(all) enum Term {
  ...
  Error(String)   // error message from the parse diagnostic
}
```

`print_term` renders it as `<error: msg>`. Callers that need to check for parse errors should inspect `diagnostics()` on the parser rather than matching `Term::Error`.

`Term` also implements `ToJson` for use as a CRDT JSON bridge — e.g. serializing the AST for transport over a CRDT log.

### Lexer Diagnostics (`@loom.DiagnosticSet`)

Raised when the lexer encounters an invalid character or encoding issue.

```moonbit
pub(all) suberror LexError String  // defined in @core
```

**Example:**

```moonbit
try {
  let result = tokenize("@invalid")
} catch {
  @core.LexError(msg) => println("Lex error: " + msg)
}
```

### `ParseError`

Raised when the parser encounters unexpected tokens or malformed syntax.

```moonbit
pub suberror ParseError {
  ParseError(String)
}
```

**Example:**

```moonbit
try {
  let source_id = @loom.SourceId("parse-error-document")
  let result = parse(source_id, "() => x") // Missing parameter name
} catch {
  ParseError(msg) => println("Parse error: " + msg)
}
```

---

## 5. CST Key Types

All CST types come from the `seam` package (`core/seam/`).

- **`CstNode`** — Immutable, 0-relative CST node with private children, `SyntaxPolicy`, text length, collection hash, and token count. Node offsets are external; unchanged regions are structurally shareable. Observe it through `kind()`, `children()`, `text_len()`, `token_count()`, and `has_any_error()`.
- **`CstToken`** — Leaf token with kind, source-span text, and cached structural hash.
- **`SyntaxNode`** — Ephemeral positioned view over a `CstNode`. Computes absolute UTF-16 code-unit offsets on demand via parent pointers; not stored persistently. Use `cst_node()` to obtain the underlying 0-relative `CstNode` (for example, when calling `TreeExportSpec::export_flat_tree`).
- **`RawKind`** — Language-agnostic node/token kind (a newtype over `Int`).
- **`SyntaxPolicy`** — Immutable CST metadata policy (`trivia_kinds`, `error_kinds`, `incomplete_kind`) replacing the retired `IsTrivia` / `IsError` / `IsEof` traits.
- **`TreeExportSpec` / `FlatTree`** — Dense `0..=65535` export mapping and flat post-order buffer for external editor parse trees such as `@dowdiness/loom-codemirror`.

**Example:**

```moonbit
let source_id = @loom.SourceId("cst-document")
let (cst, diagnostics) = parse_cst(source_id, "(x) => x + 1")
let syntax = @seam.SyntaxNode(cst)
// syntax.start() == 0, syntax.end() == 12

let term = parse(source_id, "(x) => x + 1")
// Term::Lam("x", Term::Bop(Plus, Term::Var("x"), Term::Int(1)))

for child in syntax.children() {
  // child.start(), child.end(), child.kind()
}
```

---

## 6. Parser & Reactive APIs (Loom 1.0)

In Loom 1.0, grammar integration and reactive caching are cleanly split across `core/loom` (`dowdiness/loom`) and `core/reactive` (`dowdiness/loom_reactive`). The retired `LanguageSpec`, `ParserContext`, `new_imperative_parser`, and `new_parser` APIs have been removed.

See [choosing-a-parser.md](../../docs/guides/choosing-a-parser.md) and [loom-api-specification.md](../../docs/reference/loom-api-specification.md) for the complete specification.

### `Language[T, K]` and `Lexer[T]`

Each grammar integrates via a single `@loom.Language[T, K]` value bundling:

- A `@loom.Lexer[T]` (`Lexer::stateless`, `Lexer::stateful`, or `Lexer::chunked` over `@loom.LexCursor`, or `Lexer::whole_source`).
- A recursive-descent parse function over `@loom.SyntaxContext[T, K, S, N]` (with default `token_kind` emission, uniform `kind?` / `immediately?`, and `wrap()` boundary validation).
- Kind/policy metadata via `TokenKinds`, `SyntaxKinds`, and `@seam.SyntaxPolicy`.

### `@loom.Parser` (Imperative, no `incr` dependency)

`@loom.Parser` owns the incremental parse session in `core/loom/`:

- `apply_changes(@text_change.ChangeSet) -> ParseSnapshot raise SourceMismatch`
- `draft_changes(@text_change.ChangeSet) -> Draft raise SourceMismatch` (stage speculative changes, promote with `Draft::commit()`)
- `replace_source(String) -> ParseSnapshot`
- `snapshot() -> ParseSnapshot`
- `source_id() -> @diagnostic.SourceId`

### `@loom_reactive.Parser` (Reactive, built on `dowdiness/incr`)

`@loom_reactive.Parser` wraps `@loom.Parser` in `core/reactive/`:

- Reactive cells: `source()`, `syntax_tree()`, `diagnostics()`, `state()`, `runtime()`
- Updates: `apply_changes(...)`, `draft_changes(...)` / `Draft::commit()`, `replace_source(...)`
- History & semantic projection: `edits_between(from~, to~) -> EditHistory` and `keep_last_good` (`Candidate`, `AcceptedModel`, `ModelState`)

### Diagnostic Projection (`libs/diagnostic`)

For embedded languages parsed in 0-relative local coordinates, `libs/diagnostic` provides `TextProjection`, `OffsetProjection`, `DiagnosticFix::project`, and `Diagnostic::project` (with checked `Int32` overflow and monotonic fix validation) to map local diagnostics back onto host document coordinates.

---

## 7. Usage Examples

### Identity Function

```moonbit
let source_id = @loom.SourceId("identity-document")
let identity = parse(source_id, "(x) => x")
print_term(identity)
// "(x) => x"
```

### Function Application

```moonbit
let source_id = @loom.SourceId("application-document")
let apply = parse(source_id, "((x) => x) 42")
print_term(apply)
// "(((x) => x) 42)"
```

### Arithmetic Operations

```moonbit
let source_id = @loom.SourceId("arithmetic-document")
let arithmetic = parse(source_id, "10 - 5 + 2")
print_term(arithmetic)
// "((10 - 5) + 2)"
```

### Conditional Expressions

```moonbit
let source_id = @loom.SourceId("conditional-document")
let conditional = parse(source_id, "if x then y else z")
print_term(conditional)
// "if x then y else z"
```

### Complex Nested Expression

```moonbit
let source_id = @loom.SourceId("nested-document")
let complex = parse(source_id, "(f, x) => if f x then x + 1 else x - 1")
print_term(complex)
// "(f, x) => (if (f x) then (x + 1) else (x - 1))"
```

### Church Numerals

```moonbit
// Church encoding of number 2
let source_id = @loom.SourceId("church-document")
let two = parse(source_id, "(f, x) => f (f x)")
print_term(two)
// "(f, x) => (f (f x))"
```
