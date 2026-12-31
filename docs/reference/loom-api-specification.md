# Loom API Specification

**Module:** `dowdiness/loom`
**MoonBit:** 1.0

Loom is a general-purpose incremental parser framework for MoonBit. Given a language's lexer and grammar rules, it maintains a lossless Concrete Syntax Tree (CST) and structured diagnostics across text edits, reusing unchanged subtrees automatically and optionally integrating with a reactive computation graph.

## 1. How Loom Works

Every parse follows a single pipeline:

1. **Text & Edits (`dowdiness/text_change`)**: A document starts as a `String` and evolves through validated `ChangeSet` edits in UTF-16 code-unit coordinates.
2. **Total Lexing (`Lexer[T]`)**: The lexer tokenizes every character—including whitespace and comments (*trivia*)—into a gap-free `LexResult[T]`. On edit, stateless and stateful lexers re-lex only the affected region.
3. **Structured Parsing (`SyntaxContext[T, K, S, N]`)**: Grammar rules consume tokens and build a lossless CST (`@seam.SyntaxNode`) alongside a `DiagnosticSet`, reusing unchanged subtrees from the previous parse whenever their tokens, lookahead extent, parser state `S`, node-local key `N?`, and depth-check reach still match.
4. **Optional Downstream Layers**:
   - **AST Lowering (`CstFold[Ast]`)**: Folds the CST into a typed AST while memoizing reused subtrees.
   - **Reactive Graph (`dowdiness/loom_reactive`)**: Exposes parse outputs as reactive cells and maintains last-good semantic state during broken intermediate edits.
   - **Identity Projection (`dowdiness/loom/projection`)**: Preserves stable IDs for projected items (outline entries, settings, graph nodes) across edits.

### Foundation Modules

Loom builds on four focused libraries:

| Module | Responsibility |
| --- | --- |
| `dowdiness/seam` | Language-agnostic lossless CST: immutable position-independent `CstNode`, positioned cursor view `SyntaxNode`, and raw kind traits |
| `dowdiness/diagnostic` | Document identity (`SourceId`), UTF-16 spans (`TextRange`), structured `Diagnostic` values, and plain-text rendering |
| `dowdiness/text_change` | UTF-16 text edits: single `TextChange` and validated, atomic multi-edit `ChangeSet` |
| `dowdiness/incr` | Demand-driven reactive computation graph (`Runtime`, `Derived`); imported only by `dowdiness/loom_reactive` |

### Package Layout

Loom is organized into four packages with unidirectional dependencies:

| Package | When to Import | Key Public Types |
| --- | --- | --- |
| `dowdiness/loom` | Always. Standalone CLI tools, compilers, and batch/incremental parsers (no `@incr` dependency) | `TokenKinds`, `SyntaxKinds`, `LexCursor`, `Lexer[T]`, `LexEmitter[T]`, `Language[T, K]`, `Parser`, `ParseSnapshot`, `DiagnosticSet`, `SourceMismatch`, `ProjectedSnapshot[P]`, `AnchoredParser`, `AnchoredDraft`, `HostEditPlan`, `HostEditOutcome[T]`, `CstFold[Ast]`, `SyntaxContext[T, K, S, N]`, `CompletedMarker`, `Backtrack`, `Recover` |
| `dowdiness/loom_reactive` | IDEs, language servers, and live editors needing reactive incremental propagation | `@loom_reactive.Parser`, `LastGood[Model, Reason]`, `Analyzer[Model, Reason]`, `Candidate[Model]`, `Verdict[Model, Reason]`, `AcceptedModel[Model]`, `ModelState[Model, Reason]`, `EditHistory` |
| `dowdiness/loom/projection` | Applications projecting syntax items to stable external IDs across edits | `EdgeEdit`, `LeafSpan[Key]`, `IdentifiedLeaf[Key, Id]`, `IdentityBaseline[Key, Id]`, `StringIdPool[Key]`, `follow_untouched_range` |
| `dowdiness/loom/testing` | Grammar test suites verifying incremental equivalence | `assert_changes_match_full_parse`, `assert_snapshot_covers_source` |

Grammar rules can be written directly in MoonBit against `SyntaxContext[T, K, S, N]` or generated with `loomgen`.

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
pub(open) trait TokenKinds : Eq + Show {
  fn eof() -> Self
  fn error() -> Self
}

pub(open) trait SyntaxKinds : @seam.ToRawKind {
  fn root() -> Self
  fn error() -> Self
  fn error_kinds() -> ReadOnlyArray[Self] = _  // defaults to [Self::error()]
  fn trivia_kinds() -> ReadOnlyArray[Self] = _ // defaults to []
  fn incomplete() -> Self? = _                 // defaults to None
}
```

- `TokenKinds::eof()`: End-of-input sentinel token. `Show` provides token names for expected-token diagnostics.
- `TokenKinds::error()`: Token kind emitted for unrecognized input.
- `SyntaxKinds::root()`: Kind of the root CST node.
- `SyntaxKinds::trivia_kinds()`: Syntax kinds skipped during lookahead and attached automatically to the CST (mapped from `T` via `token_kind`). Cached once in `Language` as a `@seam.SyntaxPolicy`.
- `SyntaxKinds::error()` / `error_kinds()` / `incomplete()`: Default error node kind for recovery, kinds classified as errors in `@seam.SyntaxPolicy` (defaults to `[Self::error()]`; `Language` always unions `Self::error()` into the policy so overriding with `[ErrorToken]` still classifies `Self::error()`), and optional truncated-input sentinel at EOF.

### 3.2 Lexing

Choose one of three `Lexer[T]` strategies depending on your language:

- **`Lexer::stateless((LexCursor) -> LexStep[T])`**: Context-free lexer. Each token reads through `LexCursor` (which automatically tracks lookahead extent), so edits automatically re-lex only the local changed region and rewind past any multi-character lookahead overlapping the edit.
- **`Lexer::stateful` / `Lexer::chunked`**: Mode-dependent lexers (e.g., fenced code blocks, nested comments, string interpolation). All state lives in an immutable mode value `M : Eq`; both single-token (`Lexer::stateful`) and multi-token (`Lexer::chunked`) steps read through `LexCursor`, and Loom automatically tracks lookahead and checkpoints `M` per chunk entry boundary where `can_resume(mode)` holds.
- **`Lexer::whole_source((String, LexEmitter[T]) -> Unit)`**: Whole-source lexer for integrating an existing external tokenizer through a coordinate-frame-pure `LexEmitter[T]`. Supports zero-length synthetic tokens (`zero_token`, such as automatic semicolon insertion) and bounded diagnostics (`diagnostic`) with exact UTF-16 offset tracking.

`Stateless` and `Stateful` step functions must be:
1. **Deterministic**: Identical remaining input (and mode) always yields the identical `LexStep`.
2. **Strictly progressing**: Loom calls a step only while input remains, and every variant consumes at least one UTF-16 code unit. There is no end-of-input variant.
3. **Total**: Never raise. Report a character that starts no token via `UnexpectedChar`, a malformed token via `Invalid`, and a construct left open at the end of the source via `Incomplete`.

Loom enforces the coverage of the source and aborts when a lexer breaks it: tokens must cover the source exactly, so a chunked step must emit at least one token. A token should also not end inside a surrogate pair. Loom keeps the tree text exact even then, so this is a grammar quality rule, checked by `@testing.assert_snapshot_covers_source`.

```moonbit
#derive(Eq, @debug.Debug)
pub(all) enum LexStep[T] {
  Token(T, len~ : Int32)
  Invalid(offset~ : Int32, len~ : Int32, message~ : String)
  Incomplete(expected~ : String)
  UnexpectedChar(message~ : String)
}

#derive(Eq, @debug.Debug)
pub struct TokenInfo[T] {
  token : T
  len : Int32
}
pub fn[T] TokenInfo::TokenInfo(token : T, len~ : Int32) -> TokenInfo[T]

#derive(Eq, @debug.Debug)
pub struct LexResult[T] { /* private */ }
pub fn[T] LexResult::tokens(self : LexResult[T]) -> ReadOnlyArray[TokenInfo[T]]
pub fn[T] LexResult::starts(self : LexResult[T]) -> ReadOnlyArray[Int32]
pub fn[T] LexResult::diagnostics(self : LexResult[T]) -> DiagnosticSet

pub type LexCursor // abstract: tracks max_read automatically
pub fn LexCursor::LexCursor(src : String, base~ : Int32 = 0) -> LexCursor
pub fn LexCursor::max_read(self : LexCursor) -> Int32
pub fn LexCursor::at(self : LexCursor, offset : Int32) -> Int32
pub fn LexCursor::is_eof(self : LexCursor, offset : Int32) -> Bool
pub fn LexCursor::starts_with(self : LexCursor, prefix : String) -> Bool
pub fn LexCursor::range_equals(self : LexCursor, start : Int32, end : Int32, expected : String) -> Bool
pub fn LexCursor::text(self : LexCursor, start : Int32, end : Int32) -> String
pub fn LexCursor::next_cu_len(self : LexCursor, offset : Int32) -> Int32
pub fn LexCursor::skip_while(self : LexCursor, start : Int32, pred : (UInt16) -> Bool) -> Int32

pub struct Lexer[T] { /* private */ }
pub fn[T : TokenKinds] Lexer::stateless(step : (LexCursor) -> LexStep[T]) -> Lexer[T]
pub fn[T : TokenKinds, M : Eq] Lexer::stateful(
  initial_mode~ : M,
  step~ : (LexCursor, M) -> (LexStep[T], M),
  can_resume? : (M) -> Bool,
) -> Lexer[T]
pub fn[T : Eq, M : Eq] Lexer::chunked(
  initial_mode~ : M,
  step~ : (LexCursor, M, LexEmitter[T]) -> M,
  can_resume~ : (M) -> Bool,
) -> Lexer[T]
pub fn[T : Eq] Lexer::whole_source(lex : (String, LexEmitter[T]) -> Unit) -> Lexer[T]
pub fn[T : TokenKinds] Lexer::lex(
  self : Lexer[T],
  source : String,
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> LexResult[T]
```

For `LexStep::UnexpectedChar`, Loom consumes the whole character, including both halves of a surrogate pair, and appends it to `message`: `UnexpectedChar(message="unexpected character")` reports `unexpected character: 😀`.

In `LexStep::Invalid`, `offset` and `len` are relative to the current `LexCursor` position (`offset = 0` at the token start), allowing exact diagnostics inside compound tokens (for example, highlighting `\q` inside `"hello \q world"`).

### 3.3 Language Configuration

`Language[T, K]` bundles a lexer, root grammar function, and parser tuning parameters into an immutable value, typically defined once as a module-level `pub let`:

```moonbit
pub struct Language[T, K] { /* private */ }
pub fn[T : TokenKinds, K : SyntaxKinds] Language::Language(
  lexer~ : Lexer[T],
  token_kind~ : (T) -> K,
  parse~ : (SyntaxContext[T, K, Unit, Unit]) -> Unit,
  reuse_threshold? : Int32,
  max_errors? : Int32,
  max_depth? : Int32,
  definitions? : Definitions,
) -> Language[T, K]
pub fn[T : TokenKinds, K : SyntaxKinds, S, N] Language::stateful(
  lexer~ : Lexer[T],
  token_kind~ : (T) -> K,
  initial_state~ : S,
  parse~ : (SyntaxContext[T, K, S, N]) -> Unit,
  reuse_threshold? : Int32,
  max_errors? : Int32,
  max_depth? : Int32,
  definitions? : Definitions,
) -> Language[T, K]
pub fn[T, K] Language::policy(self : Language[T, K]) -> @seam.SyntaxPolicy
pub fn[T, K] Language::parse_once(
  self : Language[T, K],
  source : String,
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> ParseSnapshot
```

- `token_kind`: Total mapping `(T) -> K` used to classify and emit trivia in `K`'s `RawKind` namespace (short-circuited with zero calls when `K::trivia_kinds()` is empty).
- `reuse_threshold`: Minimum UTF-16 length for a subtree to be considered for reuse (default: `16`).
- `max_errors`: Maximum diagnostics recorded per parse before suppressing further entries (default: `50`).
- `max_depth`: Optional limit on simultaneously open nodes (`node` / `wrap`) checked by `SyntaxContext::depth_exceeded()` and enforced during incremental reuse. It bounds active recursion depth, not the total CST height built by iterative left-recursive `wrap` loops.
- `definitions`: Optional `Definitions(names~ : (@seam.CstNode) -> Set[String], may_occur? : (String) -> Bool)` for grammars that ask `SyntaxContext::is_defined(name)`. A full parse then runs the parser twice, and an edit that changes the defined names parses again the nodes that asked for them and the nodes around those.
- `policy`: Returns the immutable `@seam.SyntaxPolicy` derived from `K::trivia_kinds()`, `K::error_kinds()`, and `K::incomplete()`.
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
pub fn[T, K] Parser::Parser(
  source : String,
  language : Language[T, K],
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> Parser
pub fn Parser::source_id(self : Parser) -> @diagnostic.SourceId
pub fn Parser::snapshot(self : Parser) -> ParseSnapshot
#derive(Eq, @debug.Debug)
pub suberror StaleDraft {
  StaleDraft(base_revision~ : Int32, current_revision~ : Int32)
}
pub impl Show for StaleDraft
pub impl Show for SourceMismatch

pub struct Draft {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : DiagnosticSet
  reuse_count : Int32
  base_revision : Int32
  // private fields
}
pub impl @diagnostic.SourceResolver for Draft
pub fn Draft::ensure_fresh(self : Draft) -> Unit raise StaleDraft
pub fn Draft::commit(self : Draft) -> ParseSnapshot raise StaleDraft

pub fn Parser::apply_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> ParseSnapshot raise SourceMismatch
pub fn Parser::draft_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> Draft raise SourceMismatch
pub fn Parser::replace_source(self : Parser, source : String) -> ParseSnapshot
```

- `apply_changes(changes)`: Applies a validated `ChangeSet` atomically. Raises `SourceMismatch` if `changes.old_length` does not match the current source length, leaving the previous snapshot untouched.
- `draft_changes(changes)`: Incrementally parses `changes` without mutating committed parser state, returning a read-only `Draft`. Call `Draft::commit()` to promote it in O(1) without re-parsing (raising `StaleDraft` if the parser has advanced), or discard it with zero side effects.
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

Grammar rules take a `SyntaxContext[T, K, S, N]` (`S = Unit, N = Unit` for stateless grammars) and compose a small set of orthogonal primitives:

- **Trivia-skipping lookahead**: `peek`, `peek_ahead`, `peek_past`, and `at` inspect significant tokens; passing `immediately=true` to `at`, `eat`, or `expect` requires adjacency with no intervening trivia. Every lookahead call automatically records its reach so incremental reuse invalidates a node if tokens within its lookahead window are edited.
- **Parser-directed lexing**: `relex(lexer, until?, immediately?)` reads what comes next with another `Lexer[T]`, where only the parser knows how the source has to be read. With `until`, the lexer gets the text in front of the first accepted token as a whole source. Without it, the lexer reads one token (or one chunk), and the interrupted lexer goes on behind it in its own mode. All other methods see the new tokens; a rollback restores the old ones. See the [ADR](../decisions/2026-12-31-parser-directed-lexing.md).
- **Cascade-friendly actions**: Token-consuming and diagnostic methods (`bump`, `expect`, `insert_empty`) return `Unit` so they chain with MoonBit's `..` operator; predicates (`at`, `eat`) return `Bool`.
- **Scoped node construction**: Nodes are created with `node(kind, key?, body)`, `recover(kind, sync_at~, key?, body)`, and left-recursive `wrap(completed, kind, body)`. Callbacks are error-polymorphic (`raise?`), so rules that do not raise stay `noraise`.
- **Typed context-sensitive reuse**: `state()` reads the active parser state `S` and `with_state(next, body)` replaces it for a region (restoring on exit). Optional `key? : N` on `node` / `recover` attaches a node-local `Eq` key checked only on that node without leaking to children. Every node reuses an earlier node only when both `S` and `N?` match by `Eq`.
- **Reuse-aware nesting limits**: `depth_exceeded()` checks open CST nesting against `max_depth` and tracks the deepest depth checked inside each reusable subtree.
- **Document-wide names**: `is_defined(name)` tells whether the document defines `name` anywhere, and `collecting_definitions()` whether this run only collects the names (see `Definitions`).

```moonbit
pub(all) suberror Backtrack
pub(all) suberror Recover

pub struct CompletedMarker { /* private */ }

pub struct SyntaxContext[T, K, S, N] { /* private */ }

// Source metadata and lookahead (significant tokens)
pub fn[T, K, S, N] SyntaxContext::source_id(self : SyntaxContext[T, K, S, N]) -> @diagnostic.SourceId
pub fn[T : TokenKinds, K, S, N] SyntaxContext::peek(self : SyntaxContext[T, K, S, N]) -> T
pub fn[T : TokenKinds, K, S, N] SyntaxContext::peek_ahead(self : SyntaxContext[T, K, S, N], offset : Int32) -> T
pub fn[T : TokenKinds, K, S, N] SyntaxContext::peek_past(self : SyntaxContext[T, K, S, N], skip : (T) -> Bool) -> T
pub fn[T : TokenKinds, K, S, N] SyntaxContext::at(self : SyntaxContext[T, K, S, N], token : T, immediately? : Bool = false) -> Bool
pub fn[T : TokenKinds, K, S, N] SyntaxContext::at_eof(self : SyntaxContext[T, K, S, N]) -> Bool
pub fn[T, K, S, N] SyntaxContext::current_text(self : SyntaxContext[T, K, S, N]) -> StringView
pub fn[T, K, S, N] SyntaxContext::current_range(self : SyntaxContext[T, K, S, N]) -> @diagnostic.TextRange

// Reading what comes next with another lexer
pub fn[T, K, S, N] SyntaxContext::relex(
  self : SyntaxContext[T, K, S, N],
  lexer : Lexer[T],
  until? : (T) -> Bool,
  immediately? : Bool = false,
) -> Unit

// Parser state and nesting limit
pub fn[T, K, S, N] SyntaxContext::state(self : SyntaxContext[T, K, S, N]) -> S
pub fn[T, K, S, N, R] SyntaxContext::with_state(
  self : SyntaxContext[T, K, S, N],
  state : S,
  body : () -> R raise?,
) -> R raise?
pub fn[T, K, S, N] SyntaxContext::depth_exceeded(self : SyntaxContext[T, K, S, N]) -> Bool

// Names defined anywhere in the document
pub fn[T, K, S, N] SyntaxContext::is_defined(self : SyntaxContext[T, K, S, N], name : String) -> Bool
pub fn[T, K, S, N] SyntaxContext::collecting_definitions(self : SyntaxContext[T, K, S, N]) -> Bool

// Token consumption and placeholder insertion
pub fn[T, K : SyntaxKinds, S, N] SyntaxContext::bump(self : SyntaxContext[T, K, S, N], kind? : K) -> Unit
pub fn[T, K : SyntaxKinds, S, N] SyntaxContext::bump_as_error(self : SyntaxContext[T, K, S, N]) -> Unit
pub fn[T : TokenKinds, K : SyntaxKinds, S, N] SyntaxContext::eat(self : SyntaxContext[T, K, S, N], token : T, kind? : K, immediately? : Bool = false) -> Bool
pub fn[T : TokenKinds, K : SyntaxKinds, S, N] SyntaxContext::expect(self : SyntaxContext[T, K, S, N], token : T, kind? : K, immediately? : Bool = false) -> Unit
pub fn[T, K : SyntaxKinds, S, N] SyntaxContext::insert_empty(self : SyntaxContext[T, K, S, N], kind : K) -> Unit

// Structured nodes, backtracking, lookahead, and error recovery
pub fn[T, K : SyntaxKinds, S : Eq, N : Eq] SyntaxContext::node(
  self : SyntaxContext[T, K, S, N],
  kind : K,
  key? : N,
  body : () -> Unit raise?,
) -> CompletedMarker raise?
pub fn[T, K : SyntaxKinds, S, N] SyntaxContext::wrap(
  self : SyntaxContext[T, K, S, N],
  completed : CompletedMarker,
  kind : K,
  body : () -> Unit raise?,
) -> CompletedMarker raise?
pub fn[T : TokenKinds, K : SyntaxKinds, S : Eq, N : Eq] SyntaxContext::recover(
  self : SyntaxContext[T, K, S, N],
  kind : K,
  sync_at~ : (T) -> Bool,
  key? : N,
  body : () -> Unit raise Recover,
) -> CompletedMarker
pub fn[T, K, S, N, R] SyntaxContext::try_parse(
  self : SyntaxContext[T, K, S, N],
  body : () -> R raise Backtrack,
) -> R?
pub fn[T, K, S, N, R] SyntaxContext::lookahead(
  self : SyntaxContext[T, K, S, N],
  body : () -> R raise?,
) -> R raise?
pub fn[T : TokenKinds, K : SyntaxKinds, S, N] SyntaxContext::skip_until(self : SyntaxContext[T, K, S, N], stop : (T) -> Bool) -> Int32
pub fn[T : TokenKinds, K : SyntaxKinds, S, N] SyntaxContext::skip_until_balanced(
  self : SyntaxContext[T, K, S, N],
  open : (T) -> Bool,
  close : (T) -> Bool,
) -> Int32

// Diagnostics
pub fn[T, K, S, N] SyntaxContext::report(self : SyntaxContext[T, K, S, N], diagnostic : @diagnostic.Diagnostic) -> Unit
pub fn[T, K, S, N] SyntaxContext::error_at_current(
  self : SyntaxContext[T, K, S, N],
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit
pub fn[T, K, S, N] SyntaxContext::error_at(
  self : SyntaxContext[T, K, S, N],
  range : @diagnostic.TextRange,
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit
pub fn[T, K, S, N] SyntaxContext::error_expected(
  self : SyntaxContext[T, K, S, N],
  expected : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit
```

`SyntaxContext::lookahead` executes `body` without emitting events or diagnostics, restores the token position on exit, and preserves the maximum lookahead reach for incremental reuse.

### 3.7 Host-Anchored Embedded Parsing

`core/loom`'s `Parser` and `ParseSnapshot` remain strictly 0-relative. For embedded languages (fenced code blocks, template expressions, DSL literals), compose outer host-projection wrappers:

- **`Language::parse_slice(host_source, start~, end~, host_source_id~, local_source_id~)`**: Validates `[start, end)` bounds and UTF-16 surrogate boundaries, parses the local slice in a 0-relative frame, and returns `ProjectedSnapshot[@diagnostic.OffsetProjection]`.
- **`ProjectedSnapshot[P]`**: Generic over any `P : @diagnostic.TextProjection` (including non-linear projections such as escaped strings or Markdown blockquotes). Validates mapped host bounds, UTF-16 boundaries, and source correspondence (`TextProjection::verify_source`) at construction time, eagerly projects `inner.diagnostics` via `DiagnosticSet::project`, and implements `@diagnostic.SourceResolver` for `host_source`. Infallible O(1) host-anchored `syntax()` and `shift_to(base_offset, host_source)` (O(1) CST reuse, O(slice length) text check, linear diagnostic re-projection) are statically restricted to `ProjectedSnapshot[@diagnostic.OffsetProjection]`.
- **`partition_host_changes(changes, start, end, start_bias~, end_bias~)`**: Pure algebraic classifier returning `HostEditPlan` (`Unchanged`, `Shifted`, `Interior`, or `BoundaryInvalidated(BoundaryEvent)`). Prefix/suffix hunks outside `[start, end)` are filtered out to preserve tight local `DamageRange`s and subtree reuse.
- **`AnchoredParser` & `AnchoredDraft`**: Stateful incremental embedded parser supporting direct `apply_host_changes` (`HostEditOutcome[ProjectedSnapshot[@diagnostic.OffsetProjection]]`), two-phase atomic multi-region staging via `draft_host_changes` (`HostEditOutcome[AnchoredDraft]`) + O(1) `AnchoredDraft::ensure_fresh` / `commit`, and `reanchor` (reuses the existing `CstNode` without re-parsing when slice text is unchanged).

## 4. Reactive Integration (`dowdiness/loom_reactive`)

`@loom_reactive.Parser` owns an internal `@loom.Parser` and publishes its snapshot, source, syntax tree, and diagnostics as `@incr` derived cells.

- Omit `runtime` to create a dedicated `@cells.Runtime`, or pass `runtime=rt` to share an existing runtime.
- Build any downstream derived cells on `parser.runtime()`.
- Use `source_id()` and `snapshot()` when synchronous read access is needed outside a reactive cell.

```moonbit
pub struct Parser { /* private */ }
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] Parser::Parser(
  source : String,
  language : @loom.Language[T, K],
  source_id~ : @diagnostic.SourceId = default_source_id,
  runtime? : @cells.Runtime,
  edit_history~ : EditHistoryLimit = Default::default(),
) -> Parser
pub fn Parser::source_id(self : Parser) -> @diagnostic.SourceId
pub fn Parser::snapshot(self : Parser) -> @loom.ParseSnapshot
pub fn Parser::runtime(self : Parser) -> @cells.Runtime
pub fn Parser::state(self : Parser) -> @cells.Derived[@loom.ParseSnapshot]
pub fn Parser::source(self : Parser) -> @cells.Derived[String]
pub fn Parser::syntax_tree(self : Parser) -> @cells.Derived[@seam.SyntaxNode]
pub fn Parser::diagnostics(self : Parser) -> @cells.Derived[@loom.DiagnosticSet]

pub fn Parser::apply_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch
pub fn Parser::replace_source(self : Parser, source : String) -> Unit
pub fn Parser::edits_between(
  self : Parser,
  from~ : @loom.ParseSnapshot,
  to~ : @loom.ParseSnapshot,
) -> EditHistory

pub fn[Ast : Eq] Parser::derive_ast(
  self : Parser,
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
- `Lost`: no recorded history relates the two snapshots. This happens across `replace_source`, or when the parser is configured with `EditHistoryLimit::KeepRecent(n)` and the edits since the last acceptance exceed `n` (counting the current one). Under the default `EditHistoryLimit::KeepWhileNeeded(recent=256)`, edits since the oldest attached handle's `last_accepted` are retained across arbitrarily long invalid stretches and automatically reclaimed down to `recent` edits once all attached handles advance or detach (`recent=0` reclaims accepted edits immediately).

There is no implicit text-diff fallback. The analyzer chooses an explicit identity policy for `Lost`, for example `IdentityBaseline::rematch_by_unique_key`.

`edits_between(from~, to~)` returns the same history directly, or `Lost` when either snapshot's `source_id` differs from the parser's. Both snapshots must come from the same `@loom_reactive.Parser`: parsers that share a `SourceId` cannot be distinguished.

See the [last-good semantic model guide](../guides/last-good-semantic-attachment.md) for the full contract.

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
pub(all) enum EditHistoryLimit {
  KeepWhileNeeded(recent~ : Int32)
  KeepRecent(Int32)
}
pub impl Default for EditHistoryLimit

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
pub fn[Model, Reason] Parser::keep_last_good(
  self : Parser,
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
pub using @loom {type SourceMismatch, type StaleDraft}

pub struct Draft {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : @loom.DiagnosticSet
  changes : @text_change.ChangeSet
  base_revision : Int32
  // private fields
}
pub fn Parser::draft_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> Draft raise @loom.SourceMismatch
pub impl @diagnostic.SourceResolver for Draft
pub fn Draft::commit(self : Draft) -> Unit raise @loom.StaleDraft

pub fn[Model, Reason] LastGood::evaluate(
  self : LastGood[Model, Reason],
  draft : Draft,
) -> Verdict[Model, Reason] raise @loom.StaleDraft
pub fn[Model, Reason] LastGood::apply_if_accepted(
  self : LastGood[Model, Reason],
  changes : @text_change.ChangeSet,
) -> Verdict[AcceptedModel[Model], Reason] raise @loom.SourceMismatch
pub fn[Model, Reason] LastGood::detach(self : LastGood[Model, Reason]) -> Unit
```

## 5. Stable Identity Projection (`dowdiness/loom/projection`)

When projecting syntax items into editor panels, outlines, or graph views, existing items should keep stable IDs across text insertions and deletions. `IdentityBaseline[Key, Id]` parameterizes over both the domain key type `Key` (e.g. `String` or a typed category enum) and the external identifier type `Id`, and separates heuristic editor tracking from strict causal survival:

- `from_leaves` assigns fresh IDs.
- `follow_or_rescue(edits, to=leaves, allocate~)` carries IDs through ordered edits with heuristic overlap rescue.
- `follow_untouched(edits, to=leaves, allocate~, on_edge~)` enforces strict causal survival (no overlap rescue, no resurrection): equivalent to `self.surviving_after(edits, on_edge~).reconcile_exact(to~, allocate~)`.
- `surviving_after(edits, on_edge~)` + `reconcile_exact(to~, allocate~)` split strict survival into an associative per-edit step and exact `(key, range)` reconciliation, enabling O(surviving leaves) per-edit progression across arbitrarily long invalid stretches.
- `rematch_by_unique_key(to=leaves, allocate~)` is the history-less policy for `EditHistory::Lost`.

`follow_or_rescue` projects each prior leaf range through the edits one at a time, then maps each new `LeafSpan[Key]` to a prior ID:

1. **Exact mapped range match**: Leaves whose mapped span matches a previous leaf with the same `key` keep their existing ID.
2. **Unique 1-to-1 same-key overlap**: Remaining leaves that overlap uniquely with a single unmatched previous leaf of the same `key` keep its ID (with outward re-projection for collapsed replacements).
3. **Fresh allocation**: Genuinely new leaves and ambiguous reorders receive fresh IDs from `allocate`.

`follow_untouched` (built from `follow_untouched_range`, `surviving_after`, and `reconcile_exact`) retires any prior leaf on the first edit that intersects its range — strictly inside `[start, end)` when `on_edge(key)` returns `EdgeEdit::KeepId` (`ChangeSet::overlaps`), or anywhere on `[start, end]` including edge insertions and adjacent replacements when `on_edge(key)` returns `EdgeEdit::RetireId` (`ChangeSet::touches`). Retired leaves never resurrect, and only unique exact `(key, range)` matches survive.

All edit-following APIs (`follow_untouched_range`, `surviving_after`, `follow_untouched`, `follow_or_rescue`) raise `@text_change.ChangeError` if a prior range falls outside an edit's `old_length`.

Pass the ordered edits rather than their `compose()`. A single composed change can be passed as a one-element sequence, but it can collapse a deleted leaf and a survivor onto the same range. The exact-match rule then treats that collision as ambiguous and allocates a fresh ID. Projecting edit by edit keeps them apart.

The returned leaves are in the order of `to`, so pair them with your items by index.

When no recorded history exists (`EditHistory::Lost`), use `rematch_by_unique_key`. It ignores ranges and keeps a prior ID only for a `key` that occurs exactly once in both the baseline and the new leaves. Every other leaf receives a fresh ID, so a deleted leaf's ID is never inherited through a repeated key. This only preserves identity when `key` names a semantic identity, such as a setting or binding name.

```moonbit
#derive(Eq, Hash, @debug.Debug)
pub(all) enum EdgeEdit {
  KeepId
  RetireId
}
pub impl Default for EdgeEdit

pub fn follow_untouched_range(
  range : @diagnostic.TextRange,
  edits : ArrayView[@text_change.ChangeSet],
  on_edge~ : EdgeEdit = KeepId,
) -> @diagnostic.TextRange? raise @text_change.ChangeError

#derive(Eq, @debug.Debug)
pub struct LeafSpan[Key] {
  range : @diagnostic.TextRange
  key : Key
}
pub fn[Key] LeafSpan::LeafSpan(
  range~ : @diagnostic.TextRange,
  key~ : Key,
) -> LeafSpan[Key]

#derive(Eq, @debug.Debug)
pub struct IdentifiedLeaf[Key, Id] {
  range : @diagnostic.TextRange
  key : Key
  id : Id
}
pub fn[Key, Id] IdentifiedLeaf::IdentifiedLeaf(
  range~ : @diagnostic.TextRange,
  key~ : Key,
  id~ : Id,
) -> IdentifiedLeaf[Key, Id]

#derive(Eq, @debug.Debug)
pub struct IdentityBaseline[Key, Id] {
  leaves : ReadOnlyArray[IdentifiedLeaf[Key, Id]]
}
pub fn[Key, Id] IdentityBaseline::IdentityBaseline(
  leaves : ArrayView[IdentifiedLeaf[Key, Id]],
) -> IdentityBaseline[Key, Id]
pub fn[Key, Id] IdentityBaseline::from_leaves(
  leaves : ArrayView[LeafSpan[Key]],
  allocate~ : (LeafSpan[Key]) -> Id raise?,
) -> IdentityBaseline[Key, Id] raise?
pub fn[Key, Id] IdentityBaseline::surviving_after(
  self : IdentityBaseline[Key, Id],
  edits : ArrayView[@text_change.ChangeSet],
  on_edge~ : (Key) -> EdgeEdit = _ => KeepId,
) -> IdentityBaseline[Key, Id] raise @text_change.ChangeError
pub fn[Key : Eq + Hash, Id] IdentityBaseline::reconcile_exact(
  self : IdentityBaseline[Key, Id],
  to~ : ArrayView[LeafSpan[Key]],
  allocate~ : (LeafSpan[Key]) -> Id raise?,
) -> IdentityBaseline[Key, Id] raise?
pub fn[Key : Eq + Hash, Id] IdentityBaseline::follow_untouched(
  self : IdentityBaseline[Key, Id],
  edits : ArrayView[@text_change.ChangeSet],
  to~ : ArrayView[LeafSpan[Key]],
  allocate~ : (LeafSpan[Key]) -> Id,
  on_edge~ : (Key) -> EdgeEdit = _ => KeepId,
) -> IdentityBaseline[Key, Id] raise @text_change.ChangeError
pub fn[Key : Eq + Hash, Id] IdentityBaseline::follow_or_rescue(
  self : IdentityBaseline[Key, Id],
  edits : ArrayView[@text_change.ChangeSet],
  to~ : ArrayView[LeafSpan[Key]],
  allocate~ : (LeafSpan[Key]) -> Id,
) -> IdentityBaseline[Key, Id] raise @text_change.ChangeError
pub fn[Key : Eq + Hash, Id] IdentityBaseline::rematch_by_unique_key(
  self : IdentityBaseline[Key, Id],
  to~ : ArrayView[LeafSpan[Key]],
  allocate~ : (LeafSpan[Key]) -> Id raise?,
) -> IdentityBaseline[Key, Id] raise?

pub struct StringIdPool[Key] { /* private */ }
pub fn[Key : Eq + Hash] StringIdPool::StringIdPool(
  format~ : (Key, Int32) -> String,
  baseline? : IdentityBaseline[Key, String],
) -> StringIdPool[Key]
pub fn[Key : Eq + Hash] StringIdPool::allocate(
  self : StringIdPool[Key],
  leaf : LeafSpan[Key],
) -> String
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

pub impl @loom.SyntaxKinds for Kind with root() { Program }
pub impl @loom.SyntaxKinds for Kind with error() { ErrorNode }
pub impl @loom.SyntaxKinds for Kind with trivia_kinds() { [SpaceTok] }

pub let expr_language : @loom.Language[Tok, Kind] = @loom.Language(
  lexer=@loom.Lexer::stateless(step_token),
  token_kind=tok_to_kind,
  parse=parse_program,
)
```

### 7.2 Write Grammar Rules

```moonbit
fn parse_let_stmt(ctx : @loom.SyntaxContext[Tok, Kind, Unit, Unit]) -> @loom.CompletedMarker {
  ctx.recover(LetStmt, sync_at=tok => tok is Semi || tok is Eof, () => {
    ctx.bump()
    if !ctx.eat(Ident) {
      ctx.error_expected("Ident")
      raise @loom.Recover
    }
    if !ctx.eat(Eq) {
      ctx.error_expected("Eq")
      raise @loom.Recover
    }
    let _ = parse_expr(ctx)
    let _ = ctx.eat(Semi)
  })
}

fn parse_expr(ctx : @loom.SyntaxContext[Tok, Kind, Unit, Unit]) -> @loom.CompletedMarker {
  let mut lhs = parse_atom(ctx)
  while ctx.at(Plus) {
    lhs = ctx.wrap(lhs, BinaryExpr, () => {
      ctx.bump()
      let _ = parse_atom(ctx)
    })
  }
  lhs
}

fn parse_paren_expr(ctx : @loom.SyntaxContext[Tok, Kind, Unit, Unit]) -> @loom.CompletedMarker? {
  ctx.try_parse(() => {
    ctx.node(ParenExpr, () => {
      guard ctx.eat(LParen) else { raise @loom.Backtrack }
      let _ = parse_expr(ctx)
      guard ctx.eat(RParen) else { raise @loom.Backtrack }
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
let reactive = @loom_reactive.Parser(source, expr_language, source_id~)
let ast = reactive.derive_ast(fold_expr_node)
reactive.apply_changes(changes)
let value = ast.read_or_abort()
```

### 7.4 Track Stable Projection IDs

```moonbit
fn next_identities(
  baseline : @projection.IdentityBaseline[String, String],
  leaves : ArrayView[@projection.LeafSpan[String]],
  edits : @loom_reactive.EditHistory,
) -> @projection.IdentityBaseline[String, String] {
  let pool = @projection.StringIdPool(format=(key, n) => "\{key}#\{n}", baseline~)
  let allocate = (leaf : @projection.LeafSpan[String]) => pool.allocate(leaf)
  match edits {
    Recorded(edits) => try! baseline.follow_or_rescue(edits, to=leaves, allocate~)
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
