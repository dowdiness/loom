# Loom API Specification

**Module:** `dowdiness/loom`
**MoonBit:** 1.0

Loom is a general-purpose incremental parser framework for MoonBit. Given a language's lexer and grammar rules, it maintains a lossless Concrete Syntax Tree (CST) and structured diagnostics across text edits, reusing unchanged subtrees automatically and optionally integrating with a reactive computation graph.

## 1. How Loom Works

Every parse follows a single pipeline:

1. **Text & Edits (`dowdiness/text_change`)**: A document starts as a `String` and evolves through validated `ChangeSet` edits in UTF-16 code-unit coordinates.
2. **Total Lexing (`Lexer[T]`)**: The lexer tokenizes every character—including whitespace and comments (*trivia*)—into a gap-free `LexResult[T]`. On edit, stateless and stateful lexers re-lex only the affected region.
3. **Structured Parsing (`SyntaxContext[T, K]`)**: Grammar rules consume tokens and build a lossless CST (`@seam.SyntaxNode`) alongside a `DiagnosticSet`, reusing unchanged subtrees from the previous parse whenever their tokens, lookahead extent, and context scope still match.
4. **Optional Downstream Layers**:
   - **AST Lowering (`CstFold[Ast]`)**: Folds the CST into a typed AST while memoizing reused subtrees.
   - **Reactive Graph (`dowdiness/loom/reactive`)**: Exposes parse outputs as reactive cells and maintains last-good semantic state during broken intermediate edits.
   - **Identity Projection (`dowdiness/loom/projection`)**: Preserves stable IDs for projected items (outline entries, settings, graph nodes) across edits.

### Foundation Modules

Loom builds on four focused libraries:

| Module | Responsibility |
| --- | --- |
| `dowdiness/seam` | Language-agnostic lossless CST: immutable position-independent `CstNode`, positioned cursor view `SyntaxNode`, and raw kind traits |
| `dowdiness/diagnostic` | Document identity (`SourceId`), UTF-16 spans (`TextRange`), structured `Diagnostic` values, and plain-text rendering |
| `dowdiness/text_change` | UTF-16 text edits: single `TextChange` and validated, atomic multi-edit `ChangeSet` |
| `dowdiness/incr` | Demand-driven reactive computation graph (`Runtime`, `Derived`); imported only by `dowdiness/loom/reactive` |

### Package Layout

Loom is organized into four packages with unidirectional dependencies:

| Package | When to Import | Key Public Types |
| --- | --- | --- |
| `dowdiness/loom` | Always. Standalone CLI tools, compilers, and batch/incremental parsers (no `@incr` dependency) | `TokenKinds`, `SyntaxKinds`, `Lexer[T]`, `StatefulLexer[T]`, `Language[T, K]`, `Parser`, `ParseSnapshot`, `DiagnosticSet`, `SourceMismatch`, `CstFold[Ast]`, `SyntaxContext[T, K]`, `CompletedMarker`, `ReuseScope`, `Backtrack`, `Recover` |
| `dowdiness/loom/reactive` | IDEs, language servers, and live editors needing reactive incremental propagation | `ReactiveParser`, `LastGood[Model, Reason]`, `Analyzer[Model, Reason]`, `Candidate[Model]`, `Verdict[Model, Reason]`, `AcceptedModel[Model]`, `ModelState[Model, Reason]`, `EditHistory` |
| `dowdiness/loom/projection` | Applications projecting syntax items to stable external IDs across edits | `LeafSpan`, `IdentifiedLeaf[Id]`, `IdentityBaseline[Id]`, `StringIdPool` |
| `dowdiness/loom/testing` | Grammar test suites verifying incremental equivalence | `assert_changes_match_full_parse` |

Grammar rules can be written directly in MoonBit against `SyntaxContext[T, K]` or generated with `loomgen`.

## 2. Core Concepts

### Lossless CST and Trivia

A Loom CST preserves every character of the input source verbatim, including whitespace and comments (*trivia*). Lookahead methods on `SyntaxContext` (`peek`, `at`, etc.) automatically skip trivia so grammar rules focus on significant tokens, while the framework attaches trivia to the CST transparently.

### UTF-16 Coordinates and `ChangeSet`

All offsets and lengths are UTF-16 code units matching MoonBit's `String`. Single-cursor edits, multi-cursor batch edits, and full-document replacements are represented uniformly using `dowdiness/text_change`, ensuring consistent edit propagation across parsing, reactive watches, and identity projection.

### Immutability and Zero-Copy Boundaries

Output types such as `ParseSnapshot` are `pub struct` values (readable externally, immutable by callers). Owned collections are exposed as `ReadOnlyArray[T]`, and collection inputs accept `ArrayView[T]`, allowing zero-copy sharing without exposing mutable internal buffers.

### Four-Tier Error Model

Loom separates four kinds of failure into distinct mechanisms:

| Failure Kind | Mechanism | Behavior |
| --- | --- | --- |
| **Invalid user input** (lexical or syntax errors) | Data (`DiagnosticSet` + recovered `SyntaxNode`) | Never raises across `Parser`. Every input produces a valid `ParseSnapshot`. Once diagnostics reach `max_errors`, one limit-reached diagnostic is appended and parsing finishes safely without recording more. |
| **Caller contract violation** (e.g., edit length mismatch or source resolution failure) | Concrete `suberror` (`SourceMismatch`, `DiagnosticRenderError`) | Reported with `raise`. Mutating calls like `Parser::apply_changes` roll back on error, leaving the last accepted snapshot intact. |
| **Grammar control flow** (speculative parse or sync-point recovery) | Concrete `suberror` (`Backtrack`, `Recover`) + `raise?` | Handled internally by `SyntaxContext::try_parse` and `SyntaxContext::recover`. Rules that do not use them remain `noraise`. |
| **Framework or grammar driver bug** (e.g., non-progressing `LexStep`, wrapping a lookahead-only marker) | `abort` | Fails fast so implementation bugs surface immediately during development. |

## 3. Core Package (`dowdiness/loom`)

### 3.1 Language Traits

Each language defines its token enum `T` and syntax kind enum `K` and implements `TokenKinds` and `SyntaxKinds` (either by hand or via `loomgen`):

```moonbit
pub(open) trait TokenKinds : Eq + Show + @seam.ToRawKind {
  fn eof() -> Self
  fn error() -> Self
  fn trivia() -> ReadOnlyArray[Self] = _ // defaults to []
}

pub(open) trait SyntaxKinds : @seam.ToRawKind {
  fn root() -> Self
  fn error() -> Self
  fn incomplete() -> Self = _ // defaults to Self::error()
}
```

- `TokenKinds::eof()`: End-of-input sentinel token. `Show` provides token names for expected-token diagnostics.
- `TokenKinds::error()`: Token kind emitted for unrecognized input.
- `TokenKinds::trivia()`: Token kinds skipped during lookahead and attached automatically to the CST. Cached once in `Language` as a `@seam.SyntaxPolicy`.
- `SyntaxKinds::root()`: Kind of the root CST node.
- `SyntaxKinds::error()` / `incomplete()`: Node kinds used for error recovery and truncated input at EOF.

### 3.2 Lexing

Choose one of three `Lexer[T]` strategies depending on your language:

- **`Stateless((StringView) -> LexStep[T])`**: Context-free lexer. Each token depends only on the remaining slice, so edits automatically re-lex only the local changed region.
- **`Stateful(StatefulLexer[T])`**: Mode-dependent lexer (e.g., fenced code blocks, nested comments, string interpolation). All state lives in an immutable mode value `M : Eq`; Loom checkpoints `M` per token and resumes incremental re-lexing from boundaries where `can_resume(mode)` holds.
- **`Batch((String, @diagnostic.SourceId) -> LexResult[T])`**: Whole-source lexer for integrating an existing external tokenizer. Supports zero-length synthetic tokens (such as automatic semicolon insertion) with exact UTF-16 offset tracking.

`Stateless` and `Stateful` step functions must be:
1. **Deterministic**: Identical input slice (and mode) always yields the identical `LexStep`.
2. **Strictly progressing**: Every variant except `Done` consumes at least one UTF-16 code unit without splitting a surrogate pair.
3. **Total and lossless**: Never raise; cover every character without gaps, reporting malformed spans via `Invalid` and truncated constructs via `Incomplete`.

```moonbit
#derive(Eq, @debug.Debug)
pub(all) enum LexStep[T] {
  Token(T, len~ : Int32)
  Invalid(offset~ : Int32, len~ : Int32, message~ : String)
  Incomplete(expected~ : String)
  Done
}

#derive(Eq, @debug.Debug)
pub struct TokenInfo[T] {
  token : T
  len : Int32
}
pub fn[T] TokenInfo::TokenInfo(token : T, len~ : Int32) -> TokenInfo[T]

#derive(Eq, @debug.Debug)
pub struct LexResult[T] { /* private */ }
pub fn[T] LexResult::LexResult(
  tokens : ArrayView[TokenInfo[T]],
  diagnostics? : DiagnosticSet,
) -> LexResult[T]
pub fn[T] LexResult::tokens(self : LexResult[T]) -> ReadOnlyArray[TokenInfo[T]]
pub fn[T] LexResult::starts(self : LexResult[T]) -> ReadOnlyArray[Int32]
pub fn[T] LexResult::diagnostics(self : LexResult[T]) -> DiagnosticSet

pub struct StatefulLexer[T] { /* private */ }
pub fn[T : TokenKinds, M : Eq] StatefulLexer::StatefulLexer(
  initial_mode~ : M,
  step~ : (StringView, M) -> (LexStep[T], M),
  can_resume? : (M) -> Bool,
) -> StatefulLexer[T]

pub(all) enum Lexer[T] {
  Stateless((StringView) -> LexStep[T])
  Stateful(StatefulLexer[T])
  Batch((String, @diagnostic.SourceId) -> LexResult[T])
}
pub fn[T : TokenKinds] Lexer::lex(
  self : Lexer[T],
  source : String,
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> LexResult[T]
```

In `LexStep::Invalid`, `offset` and `len` are relative to the start of the current `StringView`, allowing exact diagnostics inside compound tokens (for example, highlighting `\q` inside `"hello \q world"`).

### 3.3 Language Configuration

`Language[T, K]` bundles a lexer, root grammar function, and parser tuning parameters into an immutable value, typically defined once as a module-level `pub let`:

```moonbit
pub struct Language[T, K] { /* private */ }
pub fn[T : TokenKinds, K : SyntaxKinds] Language::Language(
  lexer~ : Lexer[T],
  parse~ : (SyntaxContext[T, K]) -> Unit,
  reuse_threshold? : Int32,
  max_errors? : Int32,
) -> Language[T, K]
pub fn[T : TokenKinds, K : SyntaxKinds] Language::parse_once(
  self : Language[T, K],
  source : String,
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> ParseSnapshot
```

- `reuse_threshold`: Minimum UTF-16 length for a subtree to be considered for reuse (default: `16`).
- `max_errors`: Maximum diagnostics recorded per parse before suppressing further entries (default: `50`).
- `parse_once`: Convenience entry point for one-shot parses when incremental state is not needed.

### 3.4 Incremental Parser and Snapshots

`Parser` manages incremental parsing for one document identified by a stable `@diagnostic.SourceId`. On each edit, it computes the minimal damaged token range (including any downstream tokens whose kind or span changed due to lexer mode shifts) and reuses unchanged subtrees top-down using an offset-independent reuse metadata tree. Each update returns an immutable `ParseSnapshot`.

```moonbit
#derive(Eq, @debug.Debug)
pub suberror SourceMismatch

#derive(Eq, @debug.Debug)
pub struct DiagnosticSet { /* private */ }
pub fn DiagnosticSet::DiagnosticSet(ArrayView[@diagnostic.Diagnostic]) -> DiagnosticSet
pub fn DiagnosticSet::empty() -> DiagnosticSet
pub fn DiagnosticSet::is_empty(self : DiagnosticSet) -> Bool
pub fn DiagnosticSet::length(self : DiagnosticSet) -> Int32
pub fn DiagnosticSet::items(self : DiagnosticSet) -> ReadOnlyArray[@diagnostic.Diagnostic]
pub fn DiagnosticSet::iter(self : DiagnosticSet) -> Iter[@diagnostic.Diagnostic]
pub fn DiagnosticSet::format(self : DiagnosticSet, line_index? : @diagnostic.LineIndex) -> Array[String]
pub fn[R : @diagnostic.SourceResolver] DiagnosticSet::render(
  self : DiagnosticSet,
  resolver : R,
  display? : &@diagnostic.TextDisplay,
) -> String raise @diagnostic.DiagnosticRenderError

#derive(Eq, @debug.Debug)
pub struct ParseSnapshot {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : DiagnosticSet
  reuse_count : Int32
  revision : Int32
}
pub impl @diagnostic.SourceResolver for ParseSnapshot

pub struct Parser { /* private */ }
pub fn[T : TokenKinds, K : SyntaxKinds] Parser::Parser(
  source : String,
  language : Language[T, K],
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> Parser
pub fn Parser::source_id(self : Parser) -> @diagnostic.SourceId
pub fn Parser::snapshot(self : Parser) -> ParseSnapshot
pub fn Parser::apply_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> ParseSnapshot raise SourceMismatch
pub fn Parser::replace_source(self : Parser, source : String) -> ParseSnapshot
```

- `apply_changes(changes)`: Applies a validated `ChangeSet` atomically. Raises `SourceMismatch` if `changes.old_length` does not match the current source length, leaving the previous snapshot untouched.
- `replace_source(source)`: Replaces the entire document text when no structured diff is available.

### 3.5 Memoized CST Folding

`CstFold[Ast]` lowers a CST into a typed AST while caching results by subtree identity so reused subtrees are not re-lowered across edits:

```moonbit
#derive(Eq, @debug.Debug)
pub struct FoldStats {
  reused : Int32
  recomputed : Int32
}

pub struct CstFold[Ast] { /* private */ }
pub fn[Ast] CstFold::CstFold(
  (@seam.CstNode, (@seam.CstNode) -> Ast) -> Ast,
) -> CstFold[Ast]
pub fn[Ast] CstFold::fold(self : CstFold[Ast], node : @seam.CstNode) -> Ast
pub fn[Ast] CstFold::stats(self : CstFold[Ast]) -> FoldStats
```

### 3.6 Structured Grammar DSL (`SyntaxContext`)

Grammar rules take a `SyntaxContext[T, K]` and compose a small set of orthogonal primitives:

- **Trivia-skipping lookahead**: `peek`, `peek_ahead`, `peek_past`, and `at` inspect significant tokens; `at_immediately` requires adjacency with no intervening trivia. Every lookahead call automatically records its reach so incremental reuse invalidates a node if tokens within its lookahead window are edited.
- **Cascade-friendly actions**: Token-consuming and diagnostic methods (`bump`, `expect`, `insert_empty`) return `Unit` so they chain with MoonBit's `..` operator; predicates (`at`, `eat`) return `Bool`.
- **Scoped node construction**: Nodes are created with `node(kind, body)`, `recover(kind, sync_at~, body)`, and left-recursive `wrap(completed, kind, body)`. Callbacks are error-polymorphic (`raise?`), so rules that do not raise stay `noraise`.
- **Context-sensitive reuse**: `with_reuse_scope(scope, body)` attaches any `Hash`-implementing grammar state (such as indentation level or nesting context) so subtrees are reused only under a matching scope.

```moonbit
pub(all) suberror Backtrack
pub(all) suberror Recover

pub struct CompletedMarker { /* private */ }

#derive(Eq, Hash)
pub struct ReuseScope { /* private */ }
pub fn[C : Hash] ReuseScope::ReuseScope(
  value : C,
  parent? : ReuseScope,
) -> ReuseScope

pub struct SyntaxContext[T, K] { /* private */ }

// Source metadata and lookahead (significant tokens)
pub fn[T, K] SyntaxContext::source_id(self : SyntaxContext[T, K]) -> @diagnostic.SourceId
pub fn[T : TokenKinds, K] SyntaxContext::peek(self : SyntaxContext[T, K]) -> T
pub fn[T : TokenKinds, K] SyntaxContext::peek_ahead(self : SyntaxContext[T, K], offset : Int32) -> T
pub fn[T : TokenKinds, K] SyntaxContext::peek_past(self : SyntaxContext[T, K], skip : (T) -> Bool) -> T
pub fn[T : TokenKinds, K] SyntaxContext::at(self : SyntaxContext[T, K], token : T) -> Bool
pub fn[T : TokenKinds, K] SyntaxContext::at_immediately(self : SyntaxContext[T, K], token : T) -> Bool
pub fn[T : TokenKinds, K] SyntaxContext::at_eof(self : SyntaxContext[T, K]) -> Bool
pub fn[T : TokenKinds, K] SyntaxContext::current_text(self : SyntaxContext[T, K]) -> StringView
pub fn[T : TokenKinds, K] SyntaxContext::current_range(self : SyntaxContext[T, K]) -> @diagnostic.TextRange

// Token consumption and placeholder insertion
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::bump(self : SyntaxContext[T, K], kind : K) -> Unit
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::bump_as_error(self : SyntaxContext[T, K]) -> Unit
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::eat(self : SyntaxContext[T, K], token : T, as_~ : K) -> Bool
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::expect(self : SyntaxContext[T, K], token : T, as_~ : K) -> Unit
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::expect_immediately(self : SyntaxContext[T, K], token : T, as_~ : K) -> Unit
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::expect_or_recover(self : SyntaxContext[T, K], token : T, as_~ : K) -> Unit raise Recover
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::bump_while(self : SyntaxContext[T, K], pred : (T) -> Bool, as_~ : K) -> Unit
pub fn[T, K : SyntaxKinds] SyntaxContext::insert_empty(self : SyntaxContext[T, K], kind : K) -> Unit

// Structured nodes, backtracking, lookahead, and error recovery
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::node(
  self : SyntaxContext[T, K],
  kind : K,
  body : () -> Unit raise?,
) -> CompletedMarker raise?
pub fn[T, K : SyntaxKinds] SyntaxContext::wrap(
  self : SyntaxContext[T, K],
  completed : CompletedMarker,
  kind : K,
  body : () -> Unit raise?,
) -> CompletedMarker raise?
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::recover(
  self : SyntaxContext[T, K],
  kind : K,
  sync_at~ : (T) -> Bool,
  body : () -> Unit raise Recover,
) -> CompletedMarker
pub fn[T, K, R] SyntaxContext::try_parse(
  self : SyntaxContext[T, K],
  body : () -> R raise Backtrack,
) -> R?
pub fn[T, K, R] SyntaxContext::lookahead(
  self : SyntaxContext[T, K],
  body : () -> R raise?,
) -> R raise?
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::skip_until(self : SyntaxContext[T, K], stop : (T) -> Bool) -> Int32
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::skip_until_balanced(
  self : SyntaxContext[T, K],
  open : (T) -> Bool,
  close : (T) -> Bool,
) -> Int32

// Context-sensitive subtree reuse scope
pub fn[T, K, R] SyntaxContext::with_reuse_scope(
  self : SyntaxContext[T, K],
  scope : ReuseScope,
  body : () -> R raise?,
) -> R raise?

// Diagnostics
pub fn[T, K] SyntaxContext::report(self : SyntaxContext[T, K], diagnostic : @diagnostic.Diagnostic) -> Unit
pub fn[T : TokenKinds, K] SyntaxContext::error_at_current(
  self : SyntaxContext[T, K],
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit
pub fn[T, K] SyntaxContext::error_at(
  self : SyntaxContext[T, K],
  range : @diagnostic.TextRange,
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit
pub fn[T : TokenKinds, K] SyntaxContext::error_expected(
  self : SyntaxContext[T, K],
  expected : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit
```

`SyntaxContext::lookahead` executes `body` without emitting events or diagnostics, restores the token position on exit, and preserves the maximum lookahead reach for incremental reuse.

## 4. Reactive Integration (`dowdiness/loom/reactive`)

`ReactiveParser` owns an internal `@loom.Parser` and publishes its snapshot, source, syntax tree, and diagnostics as `@incr` derived cells.

- Omit `runtime` to create a dedicated `@cells.Runtime`, or pass `runtime=rt` to share an existing runtime.
- Build any downstream derived cells on `parser.runtime()`.
- Use `source_id()` and `current_snapshot()` when synchronous read access is needed outside a reactive cell.

```moonbit
pub struct ReactiveParser { /* private */ }
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] ReactiveParser::ReactiveParser(
  source : String,
  language : @loom.Language[T, K],
  source_id~ : @diagnostic.SourceId = default_source_id,
  runtime? : @cells.Runtime,
) -> ReactiveParser
pub fn ReactiveParser::source_id(self : ReactiveParser) -> @diagnostic.SourceId
pub fn ReactiveParser::current_snapshot(self : ReactiveParser) -> @loom.ParseSnapshot
pub fn ReactiveParser::runtime(self : ReactiveParser) -> @cells.Runtime
pub fn ReactiveParser::snapshot(self : ReactiveParser) -> @cells.Derived[@loom.ParseSnapshot]
pub fn ReactiveParser::source(self : ReactiveParser) -> @cells.Derived[String]
pub fn ReactiveParser::syntax_tree(self : ReactiveParser) -> @cells.Derived[@seam.SyntaxNode]
pub fn ReactiveParser::diagnostics(self : ReactiveParser) -> @cells.Derived[@loom.DiagnosticSet]

pub fn ReactiveParser::apply_changes(
  self : ReactiveParser,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch
pub fn ReactiveParser::replace_source(self : ReactiveParser, source : String) -> Unit
pub fn ReactiveParser::edits_between(
  self : ReactiveParser,
  from~ : @loom.ParseSnapshot,
  to~ : @loom.ParseSnapshot,
) -> EditHistory

pub fn[Ast : Eq] ReactiveParser::derive_ast(
  self : ReactiveParser,
  algebra : (@seam.CstNode, (@seam.CstNode) -> Ast) -> Ast,
) -> @cells.Derived[Ast]
```

`derive_ast` automatically skips downstream recomputation whenever a newly folded AST is equal (`Eq`) to the previous one.

**Ownership contract:** Both `CstFold[Ast]` and `Derived[Ast]` cache and publish `Ast` values by reference without copying. Types passed to `CstFold[Ast]` / `derive_ast` must therefore be **externally immutable**—no reachable mutable `Array`, `FixedArray`, `Map`, `Ref`, or public `mut` field may be exposed through public variants or accessors. Use `ReadOnlyArray[T]` for all exposed sequence payloads and accessors—both in open `pub(all) enum` ASTs and opaque semantic IRs—for O(1) zero-copy reads (see [ADR 2026-12-13](../decisions/2026-12-13-reactive-derive-ast-ownership.md)). For semantic models that are mutable, do not implement `Eq`, or need last-good retention, subscribe to `syntax_tree()` directly or use `keep_last_good`.

### Last-Good Models

During interactive editing, tools often need to keep the most recent valid semantic model while the user is mid-keystroke. `keep_last_good(analyze)` attaches an `Analyzer` that the parser runs on the current snapshot immediately and then on every `apply_changes` / `replace_source`.

Each update runs in this order:

1. Analyze every attached handle, in attachment order.
2. Commit all of their settled states and revision counters.
3. Set the `@incr` snapshot input in one batch, invalidating reactive `state()` (on every edit) and `last_accepted()` (on `Accept`) gates.

`LastGood::state()` and `LastGood::last_accepted()` participate in `@incr` dependency tracking via lazy, GC-eligible derived gates (reclaimed by `Runtime::gc()` once detached and unsubscribed) and never run analysis. Use `LastGood::snapshot()` for non-reactive / cross-runtime reads. `detach()` stops analysis and freezes `state()`, `last_accepted()`, and `snapshot()`. Lexers, grammars, analyzers, and reactive listeners must not edit, attach to, or detach from the parser while it updates. Such calls abort before changing anything.

Each `Candidate` carries the parsed source fields (`source_id`, `source`, `syntax`, `diagnostics`), the last accepted model, and an `EditHistory` covering the edits between them:

- `Recorded(edits)`: the ordered `ChangeSet`s since the last acceptance, rejected ones included.
- `Lost`: no recorded history relates the two snapshots. This happens across `replace_source`, or once the edits since the last acceptance exceed 256 (counting the current one).

There is no implicit text-diff fallback. The analyzer chooses an explicit identity policy for `Lost`, for example `IdentityBaseline::rematch_by_unique_key`.

`edits_between(from~, to~)` returns the same history directly, or `Lost` when either snapshot's `source_id` differs from the parser's. Both snapshots must come from the same `ReactiveParser`: parsers that share a `SourceId` cannot be distinguished.

See the [last-good semantic model guide](last-good-semantic-attachment.md) for the full contract.

```moonbit
#derive(Eq, @debug.Debug)
pub struct AcceptedModel[Model] {
  model : Model
  snapshot : @loom.ParseSnapshot
}

#derive(Eq, @debug.Debug)
pub(all) enum Verdict[Model, Reason] {
  Accept(Model)
  Reject(Reason)
}

#derive(Eq, @debug.Debug)
pub enum ModelState[Model, Reason] {
  Accepted(AcceptedModel[Model])
  Rejected(
    reason~ : Reason,
    snapshot~ : @loom.ParseSnapshot,
    last_accepted~ : AcceptedModel[Model]?
  )
}
pub fn[Model, Reason] ModelState::last_accepted(
  self : ModelState[Model, Reason],
) -> AcceptedModel[Model]?

#derive(Eq, @debug.Debug)
pub(all) enum EditHistory {
  Recorded(ArrayView[@text_change.ChangeSet])
  Lost
}

#derive(Eq, @debug.Debug)
pub struct Candidate[Model] {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : @loom.DiagnosticSet
  last_accepted : AcceptedModel[Model]?
  edits : EditHistory
}

pub type Analyzer[Model, Reason] = (Candidate[Model]) -> Verdict[Model, Reason]

pub struct LastGood[Model, Reason] { /* private */ }
pub fn[Model, Reason] ReactiveParser::keep_last_good(
  self : ReactiveParser,
  analyze : Analyzer[Model, Reason],
) -> LastGood[Model, Reason]
pub fn[Model, Reason] LastGood::state(
  self : LastGood[Model, Reason],
) -> ModelState[Model, Reason]
pub fn[Model, Reason] LastGood::last_accepted(
  self : LastGood[Model, Reason],
) -> AcceptedModel[Model]?
pub fn[Model, Reason] LastGood::snapshot(
  self : LastGood[Model, Reason],
) -> ModelState[Model, Reason]
pub fn[Model, Reason] LastGood::evaluate(
  self : LastGood[Model, Reason],
  preview : Preview,
) -> Verdict[Model, Reason]
pub fn[Model, Reason] LastGood::detach(self : LastGood[Model, Reason]) -> Unit
```

## 5. Stable Identity Projection (`dowdiness/loom/projection`)

When projecting syntax items into editor panels, outlines, or graph views, existing items should keep stable IDs across text insertions and deletions. `IdentityBaseline` produces the next baseline in one of three ways:

- `from_leaves` assigns fresh IDs.
- `follow_edits(edits, to=leaves)` carries IDs through ordered edits.
- `rematch_by_unique_key(to=leaves)` is the policy for lost history.

`follow_edits` projects each prior leaf range through the edits one at a time, then maps each new `LeafSpan` to a prior ID:

1. **Exact mapped range match**: Leaves whose mapped span matches a previous leaf with the same `key` keep their existing ID.
2. **Unique 1-to-1 same-key overlap**: Remaining leaves that overlap uniquely with a single unmatched previous leaf of the same `key` keep its ID.
3. **Fresh allocation**: Genuinely new leaves and ambiguous reorders receive fresh IDs from `allocate`.

Pass the ordered edits rather than their `compose()`. A single composed change can be passed as a one-element sequence, but it can collapse a deleted leaf and a survivor onto the same range. The exact-match rule then treats that collision as ambiguous and allocates a fresh ID. Projecting edit by edit keeps them apart.

The returned leaves are in the order of `leaves`, so pair them with your items by index.

When no recorded history exists (`EditHistory::Lost`), use `rematch_by_unique_key`. It ignores ranges and keeps a prior ID only for a `key` that occurs exactly once in both the baseline and the new leaves. Every other leaf receives a fresh ID, so a deleted leaf's ID is never inherited through a repeated key. This only preserves identity when `key` names a semantic identity, such as a setting or binding name.

```moonbit
#derive(Eq, @debug.Debug)
pub struct LeafSpan {
  range : @diagnostic.TextRange
  key : String
}
pub fn LeafSpan::LeafSpan(
  range~ : @diagnostic.TextRange,
  key~ : String,
) -> LeafSpan

#derive(Eq, @debug.Debug)
pub struct IdentifiedLeaf[Id] {
  range : @diagnostic.TextRange
  key : String
  id : Id
}
pub fn[Id] IdentifiedLeaf::IdentifiedLeaf(
  range~ : @diagnostic.TextRange,
  key~ : String,
  id~ : Id,
) -> IdentifiedLeaf[Id]

#derive(Eq, @debug.Debug)
pub struct IdentityBaseline[Id] {
  leaves : ReadOnlyArray[IdentifiedLeaf[Id]]
}
pub fn[Id] IdentityBaseline::IdentityBaseline(
  leaves : ArrayView[IdentifiedLeaf[Id]],
) -> IdentityBaseline[Id]
pub fn[Id] IdentityBaseline::from_leaves(
  leaves : ArrayView[LeafSpan],
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id]
pub fn[Id] IdentityBaseline::follow_edits(
  self : IdentityBaseline[Id],
  edits : ArrayView[@text_change.ChangeSet],
  to~ : ArrayView[LeafSpan],
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id]
pub fn[Id] IdentityBaseline::rematch_by_unique_key(
  self : IdentityBaseline[Id],
  to~ : ArrayView[LeafSpan],
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id]

pub struct StringIdPool { /* private */ }
pub fn StringIdPool::StringIdPool(
  format~ : (String, Int32) -> String,
  baseline? : IdentityBaseline[String],
) -> StringIdPool
pub fn StringIdPool::allocate(self : StringIdPool, leaf : LeafSpan) -> String
```

## 6. Incremental Equivalence Testing (`dowdiness/loom/testing`)

An incremental parse must produce the exact same CST and diagnostics as parsing the edited source from scratch. `assert_changes_match_full_parse` checks that invariant and automatically records the caller's source location on failure:

```moonbit
#callsite(autofill(loc))
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] assert_changes_match_full_parse(
  old_source : String,
  changes : @text_change.ChangeSet,
  language : @loom.Language[T, K],
  source_id~ : @diagnostic.SourceId = @loom.default_source_id,
  label? : String,
  loc~ : SourceLoc,
) -> Int32 raise
```

The returned `Int32` is the number of subtrees reused during the incremental parse, which tests can assert on when specifically verifying reuse behavior.

## 7. End-to-End Example

The following walkthrough builds a tiny `let`-binding expression language (`let x = 1 + 2;`) from traits through incremental testing.

### 7.1 Define Traits, Lexer, and `Language`

```moonbit
pub impl @loom.TokenKinds for Tok with eof() { Eof }
pub impl @loom.TokenKinds for Tok with error() { Err }
pub impl @loom.TokenKinds for Tok with trivia() { [Space] }

pub impl @loom.SyntaxKinds for Kind with root() { Program }
pub impl @loom.SyntaxKinds for Kind with error() { ErrorNode }

pub let expr_language : @loom.Language[Tok, Kind] = @loom.Language(
  lexer=Stateless(step_token),
  parse=parse_program,
)
```

### 7.2 Write Grammar Rules

```moonbit
fn parse_let_stmt(ctx : @loom.SyntaxContext[Tok, Kind]) -> @loom.CompletedMarker {
  ctx.recover(LetStmt, sync_at=tok => tok is Semi || tok is Eof, () => {
    ctx
    ..bump(LetKw)
    ..expect_or_recover(Ident, as_=IdentTok)
    .expect_or_recover(Eq, as_=EqTok)
    let _ = parse_expr(ctx)
    let _ = ctx.eat(Semi, as_=SemiTok)
  })
}

fn parse_expr(ctx : @loom.SyntaxContext[Tok, Kind]) -> @loom.CompletedMarker {
  let mut lhs = parse_atom(ctx)
  while ctx.at(Plus) {
    lhs = ctx.wrap(lhs, BinaryExpr, () => {
      ctx.bump(PlusTok)
      let _ = parse_atom(ctx)
    })
  }
  lhs
}

fn parse_paren_expr(ctx : @loom.SyntaxContext[Tok, Kind]) -> @loom.CompletedMarker? {
  ctx.try_parse(() => {
    ctx.node(ParenExpr, () => {
      guard ctx.eat(LParen, as_=LParenTok) else { raise @loom.Backtrack }
      let _ = parse_expr(ctx)
      guard ctx.eat(RParen, as_=RParenTok) else { raise @loom.Backtrack }
    })
  })
}
```

### 7.3 Parse Directly or Reactively

```moonbit
let source_id = @diagnostic.SourceId("example.expr")
let source = "let x = 1 + 2;"
let changes = @text_change.ChangeSet::without_source(
  old_length=source.length(),
  edits=[{ start: 12, end: 13, text: "3" }],
)

// Direct incremental parse
let parser = @loom.Parser(source, expr_language, source_id~)
let snap = parser.apply_changes(changes)
let root = snap.syntax
let diags = snap.diagnostics

// Reactive parse with memoized AST derivation
let reactive = @reactive.ReactiveParser(source, expr_language, source_id~)
let ast = reactive.derive_ast(fold_expr_node)
reactive.apply_changes(changes)
let value = ast.read_or_abort()
```

### 7.4 Track Stable Projection IDs

```moonbit
fn next_identities(
  baseline : @projection.IdentityBaseline[String],
  leaves : ArrayView[@projection.LeafSpan],
  edits : @reactive.EditHistory,
) -> @projection.IdentityBaseline[String] {
  let pool = @projection.StringIdPool(format=(key, n) => "\{key}#\{n}", baseline~)
  let allocate = (leaf : @projection.LeafSpan) => pool.allocate(leaf)
  match edits {
    Recorded(edits) => baseline.follow_edits(edits, to=leaves, allocate~)
    Lost => baseline.rematch_by_unique_key(to=leaves, allocate~)
  }
}
```

### 7.5 Verify Incremental Equivalence

```moonbit
test "numeric literal edit matches full parse" {
  let source_id = @diagnostic.SourceId("test.expr")
  let source = "let x = 1 + 2;"
  let changes = @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[{ start: 12, end: 13, text: "3" }],
  )
  let _ = @testing.assert_changes_match_full_parse(
    source,
    changes,
    expr_language,
    source_id~,
  )
}
```
