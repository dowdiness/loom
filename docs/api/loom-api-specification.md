# Loom API Architecture and Specification

**Module:** `dowdiness/loom`
**Target Toolchain:** MoonBit 1.0 (`1.0.0-rc1+`)
**Target Audience:** Contributors new to Loom and developers building new language parsers on top of Loom

## 1. Overview and Design Philosophy

Loom is a general-purpose incremental parser framework for MoonBit. Given a language-specific lexer and grammar rules, it provides a lossless Concrete Syntax Tree (CST) that tracks edits, structured diagnostics (`Diagnostic`), subtree reuse, error recovery, and optional reactive integration.

### Relationship with Foundation Modules

Loom is built on four foundation modules with clearly separated responsibilities:

| Module | Role |
| ----- | ----- |
| `dowdiness/seam` | Language-agnostic lossless CST representation (immutable green tree `CstNode`, positioned view `SyntaxNode`, and kind traits) |
| `dowdiness/diagnostic` | Document identifier `SourceId`, UTF-16 span `TextRange`, structured `Diagnostic`, and rendering infrastructure |
| `dowdiness/text_change` | Text edit representation in UTF-16 code unit coordinates (single edit `TextChange` and atomic multi-edit `ChangeSet`) |
| `dowdiness/incr` | Salsa-style reactive computation graph (`Runtime`, `Derived`); depended on only by `dowdiness/loom/reactive` |

### Six Design Principles

1. **Lossless CST as the Single Core**: The parser's responsibility is focused on always producing and updating a complete CST (`@seam.SyntaxNode`) and diagnostic set (`DiagnosticSet`) from source text and edit diffs. AST lowering and semantic analysis attach as independent layers on top of the CST.

2. **Total, Deterministic, Lossless Lexing**: The lexer always terminates on any input (including incomplete or malformed text) and returns a `LexResult[T]` that covers every character—including whitespace and comments—without gaps. Lexical errors are represented as data via error tokens and diagnostics rather than exceptions.

3. **Single Edit Model (`ChangeSet` Consistency)**: Single edits, multi-cursor batch edits, and full-source replacements are all represented via `dowdiness/text_change`, propagating `ChangeSet` consistently through reactive transitions and projection ID realignment.

4. **Compile-Time Ownership and Immutability**: Value types such as snapshots are exposed as MoonBit `pub struct` (externally read-only). Owned arrays use `ReadOnlyArray[T]` and input array parameters use `ArrayView[T]`, guaranteeing zero-copy boundaries that cannot mutate internal buffers.

5. **Four-Tier Zero-Cost Error Handling**: Source input mistakes, caller contract violations, intra-grammar control flow, and internal invariant violations each use the most appropriate language mechanism.

6. **Idiomatic MoonBit 1.0 Throughout**: Makes full use of unified constructors (`Type::Type(...)`), optional argument forwarding (`label?` / `label?=`), `Unit`-returning DSL methods that compose with the cascade operator (`..`), error polymorphism (`raise?`) with `defer` / `errdefer`, and `#callsite(autofill(loc))`.

## 2. Error Model

Loom strictly separates four distinct categories of errors:

| Category | Representation | Boundary and Behavior |
| ----- | ----- | ----- |
| **Source input errors** (syntax/lexical mistakes in user code) | Data (`DiagnosticSet` + recovered `SyntaxNode`) | Never `raise`s across the `Parser` boundary. Even broken input always produces a valid `ParseSnapshot`. When the diagnostic count reaches `max_errors`, one limit-reached diagnostic is recorded, further diagnostics are suppressed, and parsing completes safely. |
| **Caller contract violations** (source mismatch, render resolution failure) | Concrete `suberror` (`SourceMismatch`, `DiagnosticRenderError`) | Reported via `raise E`. State-mutating `Parser::apply_changes` uses `errdefer` to guarantee that the previous accepted snapshot is never corrupted on failure. |
| **Intra-grammar control flow** (speculative backtracking, sync-point recovery) | Concrete `suberror` (`Backtrack`, `Recover`) + `raise?` | Caught by `SyntaxContext` combinators (`try_parse`, `recover`). Ordinary grammar rules that do not use them remain `noraise`. |
| **Internal invariant violations** (non-positive or out-of-bounds `LexStep`, double `wrap`, corrupted event stream) | `abort` | Indicates a bug in the framework or grammar driver. Detected immediately rather than hidden with silent clamping. |

## 3. Package Layout

Loom consists of four packages with strictly unidirectional dependencies:

| Package | Responsibility | Key Public Types |
| ----- | ----- | ----- |
| `dowdiness/loom` | Incremental CST parser core, language definition, total lexing, structured parsing DSL, memoized CST fold (no `@incr` dependency) | `TokenKinds`, `SyntaxKinds`, `Lexer[T]`, `StatefulLexer[T]`, `Language[T, K]`, `Parser`, `ParseSnapshot`, `DiagnosticSet`, `SourceMismatch`, `CstFold[Ast]`, `SyntaxContext[T, K]`, `CompletedMarker`, `ReuseScope`, `Backtrack`, `Recover` |
| `dowdiness/loom/reactive` | `@incr` reactive graph integration, derived AST cells, last-good semantic watch | `ReactiveParser`, `Accepted[M]`, `AnalysisDecision[M, R]`, `AnalysisState[M, R]`, `SemanticWatch[M, R]` |
| `dowdiness/loom/projection` | Stable syntax-leaf identity tracking across `ChangeSet` edits | `LeafSpan`, `IdentifiedLeaf[Id]`, `IdentityBaseline[Id]`, `StringIdPool` |
| `dowdiness/loom/testing` | Equivalence verification helpers comparing incremental parse against full parse | `assert_changes_match_full_parse` |

Batch tools, compilers, and embedded environments that do not need a reactive graph can depend solely on `dowdiness/loom`. Add `dowdiness/loom/reactive` when building IDEs or live editors that require reactive incremental propagation. Grammar rules can be written directly against `SyntaxContext[T, K]` in MoonBit or statically generated by the `loomgen` code generator.

## 4. Core Package (`dowdiness/loom`)

### 4.1 Static Language Contracts (Traits)

Constants, classifications, and display names statically bound to a language's token type `T` and syntax kind type `K` are defined via traits. They can be implemented by hand or generated automatically using `loomgen`.

```moonbit
pub(open) trait TokenKinds : Eq + Show + @seam.ToRawKind {
  fn eof() -> Self
  fn error() -> Self
  fn trivia() -> ReadOnlyArray[Self]
}

pub(open) trait SyntaxKinds : @seam.ToRawKind {
  fn root() -> Self
  fn error() -> Self
  fn incomplete() -> Self = _                  // default: Self::error()
}
```

* `TokenKinds::eof()`: Sentinel token representing end of input. `Show` is used for token display names in `expect`-style diagnostic messages.

* `SyntaxKinds::root()`: Kind of the root CST node.

* `SyntaxKinds::error()` / `incomplete()`: Node kinds inserted during error recovery and truncated input (EOF cut-off).

* `TokenKinds::trivia()`: List of token kinds treated as trivia. Precomputed and cached once as a `@seam.CstMetadataPolicy` when constructing `Language`, guaranteeing a consistent per-language policy independent of input text.

### 4.2 Lexing

All offsets and lengths are measured in **UTF-16 code units**, matching MoonBit `String`. Language authors choose one of three `Lexer[T]` strategies that best fits their language:

* **`Stateless`**: Context-free step function `(StringView) -> LexStep[T]`. Because each token depends only on the remaining string slice, edits automatically trigger local incremental re-lexing around the changed range.

* **`Stateful`**: Pure state-transition function `(StringView, M) -> (LexStep[T], M)` wrapped in `StatefulLexer[T]`. Loom records the mode `M` per token and resumes/converges incremental re-lexing from boundaries where `can_resume(mode)` returns true.

* **`Batch`**: Whole-source lossless lexer `(@diagnostic.SourceId, String) -> LexResult[T]`, used when integrating an existing external lexer. Supports zero-length synthetic tokens (such as automatic semicolon insertion) with exact UTF-16 offset advancement.

Step functions (`Stateless` and `Stateful`) must satisfy three contracts:

1. **Determinism**: Always return the same `LexStep` for the same input slice (and mode).

2. **Strict progress**: Consume at least one code unit for every variant other than `Done`, without splitting a UTF-16 surrogate pair.

3. **Totality and losslessness**: Never raise; tokenize every character including whitespace and comments without gaps, returning `Invalid` for malformed input and `Incomplete` for truncated input.

```moonbit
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

pub struct StatefulLexer[T] {
  // private fields
}
pub fn[T : TokenKinds, M : Eq] StatefulLexer::StatefulLexer(
  initial_mode~ : M,
  step~ : (StringView, M) -> (LexStep[T], M),
  can_resume? : (M) -> Bool,
) -> StatefulLexer[T]

pub(all) enum Lexer[T] {
  Stateless((StringView) -> LexStep[T])
  Stateful(StatefulLexer[T])
  Batch((@diagnostic.SourceId, String) -> LexResult[T])
}
pub fn[T : TokenKinds] Lexer::lex(
  self : Lexer[T],
  source_id : @diagnostic.SourceId,
  source : String,
) -> LexResult[T]
```

* `offset` and `len` in `LexStep::Invalid` are relative to the start of the current `StringView`, enabling pinpoint diagnostics inside compound tokens (such as `\q` in `"hello \q world"`).

* `StatefulLexer` keeps all lexer state inside an immutable mode value `M`, guaranteeing safe checkpointing and incremental resumption at any token boundary.

### 4.3 Language Definition

`Language[T, K]` is an immutable bundle of everything required to incrementally parse a language. It is typically defined once as a module-level `pub let`.

```moonbit
pub struct Language[T, K] {
  // private fields
}
pub fn[T : TokenKinds, K : SyntaxKinds] Language::Language(
  lexer~ : Lexer[T],
  parse~ : (SyntaxContext[T, K]) -> Unit,
  reuse_threshold? : Int32,
  max_errors? : Int32,
) -> Language[T, K]
pub fn[T : TokenKinds, K : SyntaxKinds] Language::parse_once(
  self : Language[T, K],
  source_id : @diagnostic.SourceId,
  source : String,
) -> ParseSnapshot
```

* `reuse_threshold`: Minimum code-unit length for a subtree to be eligible for reuse (default: `16`).

* `max_errors`: Maximum number of diagnostics recorded per parse (default: `50`). When the limit is reached, one limit-reached diagnostic is recorded, further diagnostics are suppressed, and parsing completes safely without raising.

Lookahead extent tracking is performed automatically by `SyntaxContext` across all `peek`-family calls, so no manual flags are needed on `Language`.

### 4.4 Incremental Parser, Snapshots, and Memoized Fold

`Parser` holds the live incremental parse state for a single document identified by a stable `@diagnostic.SourceId`. Each update computes the minimal effective damage range (covering both the text edit and any re-lexed tokens whose kind or span changed, such as stateful mode shifts from an unclosed code fence or block comment) and reuses unchanged subtrees top-down via a persistent offset-independent metadata tree in $O(\text{depth} \times \log B)$. Each update returns an immutable `ParseSnapshot` whose fields are directly readable as a `pub struct`.

```moonbit
#derive(Eq, @debug.Debug)
pub suberror SourceMismatch

#derive(Eq, @debug.Debug)
pub struct DiagnosticSet {
  // private fields
}
pub fn DiagnosticSet::DiagnosticSet(ArrayView[@diagnostic.Diagnostic]) -> DiagnosticSet
pub fn DiagnosticSet::empty() -> DiagnosticSet
pub fn DiagnosticSet::is_empty(self : DiagnosticSet) -> Bool
pub fn DiagnosticSet::length(self : DiagnosticSet) -> Int32
pub fn DiagnosticSet::items(self : DiagnosticSet) -> ReadOnlyArray[@diagnostic.Diagnostic]
pub fn DiagnosticSet::format(self : DiagnosticSet) -> Array[String]
pub fn DiagnosticSet::format_with_line_col(self : DiagnosticSet, index : @diagnostic.LineIndex) -> Array[String]
pub fn[R : @diagnostic.SourceResolver] DiagnosticSet::render_plain(
  self : DiagnosticSet,
  resolver : R,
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

pub struct Parser {
  // private fields
}
pub fn[T : TokenKinds, K : SyntaxKinds] Parser::Parser(
  source_id : @diagnostic.SourceId,
  source : String,
  language : Language[T, K],
) -> Parser
pub fn Parser::source_id(self : Parser) -> @diagnostic.SourceId
pub fn Parser::snapshot(self : Parser) -> ParseSnapshot
pub fn Parser::apply_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> ParseSnapshot raise SourceMismatch
pub fn Parser::replace_source(self : Parser, source : String) -> ParseSnapshot
```

* `apply_changes(changes)`: Atomically applies a validated `ChangeSet` (single or multi-edit). Raises `SourceMismatch` if the source length does not match, preserving the previous accepted state via `errdefer`.

* `replace_source(source)`: Replaces the entire source text when no structured edit diff is available.

When lowering a CST into a typed AST, `CstFold[Ast]` automatically memoizes fold results for reused subtrees:

```moonbit
#derive(Eq, @debug.Debug)
pub struct FoldStats {
  reused : Int32
  recomputed : Int32
}

pub struct CstFold[Ast] {
  // private fields
}
pub fn[Ast] CstFold::CstFold(
  (@seam.SyntaxNode, (@seam.SyntaxNode) -> Ast) -> Ast,
) -> CstFold[Ast]
pub fn[Ast] CstFold::fold(self : CstFold[Ast], node : @seam.SyntaxNode) -> Ast
pub fn[Ast] CstFold::stats(self : CstFold[Ast]) -> FoldStats
```

### 4.5 Structured Parsing DSL (`SyntaxContext`, `CompletedMarker`)

Grammar rules are written as functions taking `SyntaxContext[T, K]`. The DSL is built from a minimal orthogonal set of primitives following four consistent conventions:

1. **Significant Tokens vs. Raw Stream**: `peek`, `peek_ahead`, `peek_past`, `at`, and `at_immediately` inspect significant tokens by skipping trivia (`at_immediately` requires adjacency with no intervening trivia).

2. **Advancing vs. Testing**: Operations that consume, insert, or expect tokens (`bump`, `expect`, `insert_*`) return `Unit` so they chain cleanly with MoonBit's cascade operator `..`. Predicates (`at`, `eat`) return `Bool`.

3. **Error Polymorphism (`raise?`)**: `node`, `lookahead`, and `with_reuse_scope` transparently propagate any error raised by their callback, while remaining `noraise` for rules that do not raise.

4. **Structured Node Framing (Impossible to Forget Closing)**: Nodes are always constructed via scoped `ctx.node(kind, body)`, `ctx.recover(kind, sync_at~, body)`, and left-recursive `ctx.wrap(completed, kind, body)`. Because there are no manual open/close handles, unclosed or double-closed nodes are structurally impossible.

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

// Structured nodes, backtracking, and error recovery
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

* **Context-Sensitive Reuse (`with_reuse_scope`)**: Wrap any `Hash`-implementing context value (such as indentation depth or blockquote nesting) in a `ReuseScope` to declare that subtrees may only be reused under the same context. Lookahead extent (`peek` / `peek_ahead` / `at`, etc.) is recorded automatically by `SyntaxContext` to prevent unsound reuse when tokens past a node's end are edited.

## 5. Reactive Integration (`dowdiness/loom/reactive`)

`ReactiveParser` exclusively owns an internal `@loom.Parser` and publishes each snapshot into an `@incr` reactive graph. Preventing direct external mutation of the underlying `Parser` structurally eliminates state divergence between the parser and reactive cells.

Omitting `runtime` creates a dedicated `@cells.Runtime` for the parser; passing `runtime=rt` attaches it to an existing caller-managed runtime. Downstream derived cells must always be constructed on `parser.runtime()`. `source_id()` and `current_snapshot()` provide synchronous read access for downstream attachments and diagnostic consumers.

```moonbit
pub struct ReactiveParser { /* private */ }
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] ReactiveParser::ReactiveParser(
  source_id : @diagnostic.SourceId,
  source : String,
  language : @loom.Language[T, K],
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

pub fn[Ast : Eq] ReactiveParser::derive_ast(
  self : ReactiveParser,
  fold : @loom.CstFold[Ast],
) -> @cells.Derived[Ast]
```

AST types implementing `Eq` can be derived with `derive_ast`, gaining automatic backdating (skipping downstream recomputation when the output is unchanged). AST types that contain closures or references and cannot easily implement `Eq` can subscribe to `syntax_tree()` directly or use `SemanticWatch` below.

### Last-Good Semantic Watch

During in-progress editing, UIs and type checkers often need to retain the most recent valid semantic model even while the current input is broken. `watch_semantic` handles candidate evaluation, cumulative `ChangeSet` composition from the last accepted baseline, and retention of the last accepted state in one place.

```moonbit
pub struct Accepted[M] {
  value : M
  snapshot : @loom.ParseSnapshot
}

pub(all) enum AnalysisDecision[M, R] {
  Accept(M)
  Reject(R)
}

pub enum AnalysisState[M, R] {
  Current(Accepted[M])
  Rejected(
    revision~ : Int32,
    source~ : String,
    reason~ : R,
    last_accepted~ : Accepted[M]?,
  )
}

pub struct SemanticWatch[M, R] { /* private */ }
pub fn[M, R] ReactiveParser::watch_semantic(
  self : ReactiveParser,
  evaluate : (Accepted[M]?, @loom.ParseSnapshot, @text_change.ChangeSet) -> AnalysisDecision[M, R],
) -> SemanticWatch[M, R]
pub fn[M, R] SemanticWatch::evaluate(self : SemanticWatch[M, R]) -> AnalysisState[M, R]
pub fn[M, R] SemanticWatch::last_state(self : SemanticWatch[M, R]) -> AnalysisState[M, R]?
```

The third argument (`@text_change.ChangeSet`) to the `evaluate` callback always delivers the composed edits from the last accepted baseline to the current source (single edits, multi-edits, and full-source replacements all arrive in the same type).

## 6. Stable Identity Projection (`dowdiness/loom/projection`)

When projecting text into editor settings, graph nodes, or outline entries, existing items need stable IDs across insertions and deletions. `dowdiness/loom/projection` realigns new leaf nodes (`LeafSpan`) against the last accepted baseline (`IdentityBaseline`) using the edit diff (`ChangeSet`). Exact range matches are paired first, followed by unique 1-to-1 same-key overlaps; ambiguous sibling reorders and genuinely new elements receive fresh IDs from `allocate` rather than guessing.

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
pub fn[Id] IdentityBaseline::realign(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  changes : @text_change.ChangeSet,
  allocate~ : (LeafSpan) -> Id,
) -> ReadOnlyArray[IdentifiedLeaf[Id]]
pub fn[Item, Id, StableItem] IdentityBaseline::realign_items(
  self : IdentityBaseline[Id],
  items : ArrayView[Item],
  changes : @text_change.ChangeSet,
  to_leaf~ : (Item) -> LeafSpan,
  attach_id~ : (Item, Id) -> StableItem,
  allocate~ : (LeafSpan) -> Id,
) -> ReadOnlyArray[StableItem]
pub fn[Id] IdentityBaseline::advance(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  changes : @text_change.ChangeSet,
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id]

pub struct StringIdPool { /* private */ }
pub fn StringIdPool::StringIdPool(
  format~ : (String, Int32) -> String,
  baseline? : IdentityBaseline[String],
) -> StringIdPool
pub fn StringIdPool::allocate(self : StringIdPool, leaf : LeafSpan) -> String
```

## 7. Testing Helpers (`dowdiness/loom/testing`)

Incremental optimizations (local re-lexing and subtree reuse with automatic lookahead tracking) must produce a CST and diagnostic set identical to parsing the edited source from scratch. `dowdiness/loom/testing` provides an oracle verification helper that automatically captures the caller's file and line location.

```moonbit
#callsite(autofill(loc))
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] assert_changes_match_full_parse(
  source_id : @diagnostic.SourceId,
  old_source : String,
  changes : @text_change.ChangeSet,
  language : @loom.Language[T, K],
  label? : String,
  loc~ : SourceLoc,
) -> Int32 raise
```

The return value is the number of subtrees reused during the incremental parse; assert on it only in tests that specifically verify reuse triggers.

## 8. End-to-End Usage Guide

### 8.1 Defining a Language

Implement `TokenKinds` and `SyntaxKinds` (or generate them with `loomgen`), then combine your `Lexer[T]` and root parse function into a `Language[T, K]`.

```moonbit
pub impl @loom.TokenKinds for Token with eof() { EOF }
pub impl @loom.TokenKinds for Token with error() { Error }
pub impl @loom.TokenKinds for Token with trivia() { [Whitespace] }

pub impl @loom.SyntaxKinds for SyntaxKind with root() { Document }
pub impl @loom.SyntaxKinds for SyntaxKind with error() { ErrorNode }

let markdown_lexer = @loom.StatefulLexer(
  initial_mode=LineStart,
  step=step_markdown_token,
  can_resume=mode => mode == LineStart,
)

pub let markdown_language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=Stateful(markdown_lexer),
  parse=parse_markdown_document,
)
```

### 8.2 Writing Grammar Rules (Cascade, `wrap`, Backtracking, Recovery)

Combining `ctx.node(...)`, `ctx.wrap(...)`, the cascade operator `..`, and `try_parse` / `recover` lets grammar structure read directly as code. Callbacks that may raise use arrow functions `() => { ... }`.

```moonbit
fn parse_let_statement(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> @loom.CompletedMarker {
  ctx.recover(LetStmt, sync_at=is_stmt_boundary, () => {
    ctx
    ..bump(LetKeyword)
    ..expect_or_recover(Ident, as_=IdentToken)
    .expect_or_recover(Eq, as_=EqToken)
    let _ = parse_expression(ctx)
  })
}

fn parse_lambda_params(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> @loom.CompletedMarker? {
  ctx.try_parse(() => {
    ctx.node(LambdaParams, () => {
      guard ctx.eat(LParen, as_=LParenToken) else { raise @loom.Backtrack }
      parse_param_list(ctx)
      guard ctx.eat(RParen, as_=RParenToken) else { raise @loom.Backtrack }
      guard ctx.at(Arrow) else { raise @loom.Backtrack }
    })
  })
}

fn parse_binary(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> @loom.CompletedMarker {
  let mut lhs = parse_atom(ctx)
  while ctx.at(Plus) {
    lhs = ctx.wrap(lhs, BinaryExpr, () => {
      ctx.bump(PlusToken)
      let _ = parse_atom(ctx)
    })
  }
  lhs
}
```

### 8.3 Direct Parsing and Reactive Parsing

Use `@loom.Parser` for standalone tools and batch processing, or `@reactive.ReactiveParser` when reactive diff propagation and derived ASTs are needed.

```moonbit
let source_id = @diagnostic.SourceId("doc.md")
let source = "# Hello\n"

// Direct incremental parse
let parser = @loom.Parser(source_id, source, markdown_language)
let changes = @text_change.ChangeSet(
  source_length=source.length(),
  changes=[@text_change.ReplaceRange(start=7, delete_len=0, inserted=" World")],
)
let snap = parser.apply_changes(changes)
let root = snap.syntax
let diags = snap.diagnostics

// Reactive parse and memoized AST derivation
let reactive = @reactive.ReactiveParser(source_id, source, markdown_language)
let ast = reactive.derive_ast(@loom.CstFold(markdown_fold_node))
let value = ast.read_or_abort()
```

### 8.4 Tracking Stable Projection IDs

Pass the composed `@text_change.ChangeSet` directly to `IdentityBaseline::realign` to realign leaf IDs uniformly across single and multi-edits:

```moonbit
fn update_identities(
  baseline : @projection.IdentityBaseline[String],
  leaves : ArrayView[@projection.LeafSpan],
  changes : @text_change.ChangeSet,
  pool : @projection.StringIdPool,
) -> ReadOnlyArray[@projection.IdentifiedLeaf[String]] {
  baseline.realign(
    leaves,
    changes,
    allocate=leaf => pool.allocate(leaf),
  )
}
```

### 8.5 Verifying Incremental Equivalence

```moonbit
test "heading edit matches full parse" {
  let source_id = @diagnostic.SourceId("test.md")
  let source = "# Hello\n"
  let changes = @text_change.ChangeSet(
    source_length=source.length(),
    changes=[@text_change.ReplaceRange(start=7, delete_len=0, inserted=" World")],
  )
  let _ = @testing.assert_changes_match_full_parse(
    source_id,
    source,
    changes,
    markdown_language,
  )
}
```
