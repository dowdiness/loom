# `dowdiness/loom_reactive`

`dowdiness/loom_reactive` connects a `@loom.Parser` to `@incr` so editors and tools can keep derived views and semantic models up to date across incremental edits.

Create a parser with `@loom_reactive.ReactiveParser(source, language, source_id?, runtime?)`, update it with `apply_changes(changes)` or `replace_source(source)`, and read built-in `@incr` cells via `state()`, `source()`, `syntax_tree()`, `diagnostics()`, and `derive_ast(fold)` (plus non-reactive `snapshot()`, `source_id()`, and `runtime()`).

## Attaching Live Views: `SyntaxView` vs. `LastGood`

Beyond the built-in cells, `@loom_reactive.ReactiveParser` provides two attachment handles for deriving live data from edits:

- **`parser.view(compute)` → `@loom_reactive.SyntaxView[T]`**: for pure values determined solely by the **current syntax tree**.
- **`parser.keep_last_good(analyze)` → `@loom_reactive.LastGood[Model, Reason]`**: for models that also depend on **previously accepted results** (such as stable IDs or retaining the last valid model across broken intermediate edits).

Choose between them with one question: **does your value depend only on the current syntax tree, or does it need the previous accepted result and edit history?**

## Shared Lifecycle

Both handles follow the same attach → read → detach lifecycle:

| Step | `@loom_reactive.SyntaxView[T]` | `@loom_reactive.LastGood[Model, Reason]` |
|---|---|---|
| Attach | `parser.view(compute, label?)` | `parser.keep_last_good(analyze)` |
| Callback | `(@seam.SyntaxNode) -> T` | `(@loom_reactive.Candidate[Model]) -> @loom_reactive.Verdict[Model, Reason]` |
| Read (reactive) | `view.value() -> T` | `last_good.state() -> ModelState` / `last_good.last_accepted() -> AcceptedModel?` |
| Read (non-reactive) | `view.snapshot() -> T` | `last_good.snapshot() -> ModelState` |
| Detach | `view.detach()` | `last_good.detach()` |

Both handles evaluate once when attached so their initial value is immediately available. Both `detach()` methods are idempotent and leave the parser active for other handles and future edits.

### Example: `SyntaxView`

Using the minimal `word_language` defined in [Example Language Setup](#example-language-setup) below:

```mbt check
///|
test "SyntaxView tracks edits and composes with Derived" {
  let parser = @loom_reactive.ReactiveParser("alpha beta", word_language)

  // Store the handle for the lifetime of the view; detach when closing.
  let words = parser.view(
    syntax => {
      ReadOnlyArray::from_iter(
        syntax.tokens().filter(t => t.text().trim() != "").map(t => t.text()),
      )
    },
    label="words",
  )
  assert_eq(words.value(), ["alpha", "beta"])

  // A Derived on the parser's runtime that reads words.value() tracks edits.
  let count = @incr.Derived(parser.runtime(), () => words.value().length())
  assert_eq(count.read_or_abort(), 2)

  let insert_gamma = @text_change.ChangeSet::without_source(old_length=10, edits=[
    @text_change.Edit::{ start: 10, end: 10, text: " gamma", },
  ])
  parser.apply_changes(insert_gamma)
  assert_eq(words.value(), ["alpha", "beta", "gamma"])
  assert_eq(count.read_or_abort(), 3)

  words.detach()
}
```

### Example: `LastGood`

`candidate` gives the analyzer the new `snapshot`, the previous `last_accepted` model (if any), and `edits` (`Recorded(edits)` across `apply_changes`, or `Lost` after `replace_source` or beyond a `KeepRecent(n)` hard cap). Under the default `EditHistoryLimit::KeepWhileNeeded(recent=256)`, edits since the oldest attached handle's `last_accepted` are retained across invalid stretches and automatically compacted down to `recent` edits once all handles advance. See [Last-Good Semantic Models](../../docs/api/last-good-semantic-attachment.md) for pairing `candidate.edits` with `@projection.IdentityBaseline`.

```mbt check
///|
test "LastGood retains the last accepted model and reports edit history" {
  let parser = @loom_reactive.ReactiveParser("alpha beta", word_language)

  // Store the handle for the lifetime of the document; detach when closing.
  let model = parser.keep_last_good(candidate => {
    guard candidate.diagnostics.is_empty() else { Reject("syntax error") }
    let words = ReadOnlyArray::from_iter(
      candidate.syntax
      .tokens()
      .filter(t => t.text().trim() != "")
      .map(t => t.text()),
    )
    let history_summary = match (candidate.last_accepted, candidate.edits) {
      (None, _) => "initial"
      (Some(_), Recorded(edits)) => "recorded:\{edits.length()}"
      (Some(_), Lost) => "lost"
    }
    Accept((words, history_summary))
  })

  guard model.state() is Accepted(initial) else {
    fail("expected initial Accept")
  }
  assert_eq(initial.model, (["alpha", "beta"], "initial"))

  // A broken edit is rejected while last_accepted stays available.
  let break_beta = @text_change.ChangeSet::without_source(old_length=10, edits=[
    @text_change.Edit::{ start: 6, end: 10, text: "?", },
  ])
  parser.apply_changes(break_beta)
  match model.state() {
    Rejected(reason~, last_accepted=Some(stale), ..) => {
      assert_eq(reason, "syntax error")
      assert_eq(stale.model.0, ["alpha", "beta"])
    }
    _ => fail("expected Rejected with last_accepted")
  }

  // Recovering via apply_changes delivers both edits in order.
  let fix_to_gamma = @text_change.ChangeSet::without_source(old_length=7, edits=[
    @text_change.Edit::{ start: 6, end: 7, text: "gamma", },
  ])
  parser.apply_changes(fix_to_gamma)
  assert_eq(
    model.state().last_accepted().map(a => a.model),
    Some((["alpha", "gamma"], "recorded:2")),
  )

  // replace_source discards recorded history, reporting Lost.
  parser.replace_source("delta")
  assert_eq(
    model.state().last_accepted().map(a => a.model),
    Some((["delta"], "lost")),
  )

  model.detach()
}
```

## Why There Are Two Handles

Every other difference between the two handles follows from that single pure-vs-stateful axis:

| Property | `SyntaxView[T]` | `LastGood[Model, Reason]` |
|---|---|---|
| **Input** | Current `@seam.SyntaxNode` only | `@loom_reactive.Candidate[Model]` (`snapshot`, `last_accepted`, `edits`) |
| **Evaluation timing** | **Lazy**: backed by `@incr` `Derived` + `Watch`; recomputes on read when the syntax tree changes | **Eager**: runs once on attach and once per handle on every `apply_changes` / `replace_source`, before reactive cells publish (skipped if `apply_changes` raises `SourceMismatch`) |
| **Failure handling** | None (always returns `T`) | `Verdict::{Accept(model), Reject(reason)}`; keeps `last_accepted` on rejection |
| **Type requirements** | `T : Eq`; must be externally immutable (use `ReadOnlyArray` for sequences) | No `Eq` bound on `Model` or `Reason`; do not mutate `candidate.last_accepted` |
| **Change tracking** | `@incr` `Eq` backdating reuses equal results | Explicit `EditHistory` (`Recorded(edits)` / `Lost`) for `@projection.IdentityBaseline` |
| **Cost when unread** | Skips intermediate revisions until read | Runs analyzer on every edit |

- **Why `SyntaxView` is lazy:** a pure function of the current tree produces the same answer even if intermediate edits are skipped, and `@incr` can cache and backdate equal results automatically.
- **Why `LastGood` is eager:** an analyzer that tracks stable IDs or retains the last valid model depends on the sequence of edits and must settle before reactive listeners observe the new snapshot. Eager settlement guarantees `state()` is always current without a separate settle step.

## When to Use Which

| Use case | Recommended API | Notes |
|---|---|---|
| Token roles, syntax highlighting, word/token counts | `parser.view(...)` (`SyntaxView`) | Pure `(@seam.SyntaxNode) -> T` callback; GC-rooted against `runtime().gc()`, `Eq`-cached, explicit `detach()` lifetime |
| Stateless outline or folding ranges | `parser.view(...)` (`SyntaxView`) | If UI state needs stable IDs across edits, use `LastGood` instead |
| Memoized AST cell for downstream `@incr` graphs | `parser.derive_ast(...)` | Takes a `@loom.CstFold` algebra over `@seam.CstNode` and returns an unrooted `@cells.Derived[Ast]` for in-graph composition |
| Live diagnostics | `parser.diagnostics()` | Built into `ReactiveParser` |
| Validated semantic model (settings panel, graph/node editor) | `parser.keep_last_good(...)` (`LastGood`) | Keeps the last valid model while showing live rejection reasons |
| Stable projection IDs across edits and recovery | `parser.keep_last_good(...)` (`LastGood`) | Pair `candidate.edits` with `@projection.IdentityBaseline::{follow_or_rescue, follow_untouched, rematch_by_unique_key}` |
| Partial analysis on broken syntax | `parser.keep_last_good(...)` (`LastGood`) | Return `Accept(partial_model)` if partial results are usable, or `Reject(reason)` to hold the previous model |

## Important Behavioral Differences

A few lifecycle and runtime details differ between the two handles:

1. **Reading after `detach()`:**
   - Both `SyntaxView` (`value()`, `snapshot()`) and `LastGood` (`state()`, `last_accepted()`, `snapshot()`) **return the frozen last value** from before `detach()` without aborting. Existing downstream `Derived` cells also freeze without aborting, and internal `@incr` cells are reclaimed by `Runtime::gc()` once no live subscribers remain. Detaching the last `LastGood` handle also stops edit-history recording on the parser.
2. **Reading from another `@incr` runtime:**
   - `SyntaxView::value()`, `LastGood::state()`, and `LastGood::last_accepted()` read from the parser's `@incr` runtime and **abort** if called inside another runtime's active compute while attached. Reading them at top level, outside any compute, is fine.
   - `ReactiveParser::snapshot()`, `SyntaxView::snapshot()`, and `LastGood::snapshot()` read synchronously without touching `@incr`, so calling them from another runtime's compute is safe.
3. **Observing changes from downstream `@incr` cells:**
   - Reading `view.value()` inside a `Derived` on the parser's runtime **records a dependency** and gets `Eq` backdating. After `detach()`, existing downstream `Derived` cells freeze on the last value without aborting.
   - Reading `last_good.state()` inside a `Derived` on the parser's runtime **records a dependency**, recomputes on every edit (`Accepted` or `Rejected`), and stays atomic with `parser.state()` inside an outer `Runtime::batch`.
   - Reading `last_good.last_accepted()` inside a `Derived` **records a dependency** that only invalidates downstream pull `Derived` cells on `Accept`, skipping downstream `Derived` recomputation across repeated `Reject` edits without requiring `Model : Eq` (push-mode `@incr.Effect` nodes bridge transparently through pull `Derived` cells on snapshot commits). For equal-model `Accept` edits (such as whitespace changes), project an `Eq` value in a lightweight `Derived` so `@incr` backdates downstream dependents.
4. **Reading views inside a `LastGood` analyzer:**
   - Analyzers run before the new snapshot is published to `@incr`. Inside an analyzer, `SyntaxView::value()`, `parser.state()`, `parser.syntax_tree()`, and `derive_ast` cells still reflect the **previous** revision. Always judge `candidate` (`source`, `syntax`, `diagnostics`), not views or reactive cells.
5. **Re-entrancy during parser updates:**
   - Calling `apply_changes`, `replace_source`, `keep_last_good`, or `LastGood::detach` on a parser while it is updating (lexing, parsing, settling `LastGood` analyzers, or publishing) aborts.
   - `ReactiveParser::view` and `SyntaxView::detach` are not guarded by the parser. Keep `compute` pure and never edit the parser inside it: because `compute` runs lazily on `value()`, outside the parser's update window, the parser cannot catch re-entrant edits from `compute`.

## Example Language Setup

Minimal whitespace-separated word language used by the doctests above:

```mbt check
///|
#derive(Eq)
enum DocToken {
  DocWord
  DocWs
  DocErr
  DocEof
}

///|
impl Show for DocToken with fn output(self, logger) {
  logger.write_string(
    match self {
      DocWord => "word"
      DocWs => "whitespace"
      DocErr => "error"
      DocEof => "EOF"
    },
  )
}

///|
impl @seam.ToRawKind for DocToken with fn to_raw(self) {
  @seam.RawKind(
    match self {
      DocWord => 1
      DocWs => 2
      DocErr => 3
      DocEof => 4
    },
  )
}

///|
impl @loom.TokenKinds for DocToken with fn eof() {
  DocEof
}

///|
impl @loom.TokenKinds for DocToken with fn error() {
  DocErr
}

///|
impl @loom.TokenKinds for DocToken with fn trivia() {
  [DocWs]
}

///|
enum DocKind {
  DocRoot
  DocWordNode
  DocErrKind
}

///|
impl @seam.ToRawKind for DocKind with fn to_raw(self) {
  @seam.RawKind(
    match self {
      DocRoot => 10
      DocWordNode => 11
      DocErrKind => 3
    },
  )
}

///|
impl @loom.SyntaxKinds for DocKind with fn root() {
  DocRoot
}

///|
impl @loom.SyntaxKinds for DocKind with fn error() {
  DocErrKind
}

///|
fn lex_doc_word(src : StringView) -> @loom.LexStep[DocToken] {
  if src.length() == 0 {
    return Done
  }
  let c = src[0]
  if c == ' ' || c == '\n' {
    let mut i = 1
    while i < src.length() && (src[i] == ' ' || src[i] == '\n') {
      i += 1
    }
    return Token(DocWs, len=i)
  }
  if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') {
    let mut i = 1
    while i < src.length() &&
          ((src[i] >= 'a' && src[i] <= 'z') || (src[i] >= 'A' && src[i] <= 'Z')) {
      i += 1
    }
    return Token(DocWord, len=i)
  }
  Invalid(offset=0, len=1, message="invalid char")
}

///|
fn parse_doc_words(ctx : @loom.SyntaxContext[DocToken, DocKind]) -> Unit {
  while !ctx.at_eof() {
    if ctx.at(DocWord) {
      let _ = ctx.node(DocWordNode, () => ctx.bump(DocWordNode))
    } else {
      ctx.error_at_current("expected word")
      ctx.bump_as_error()
    }
  }
}

///|
let word_language : @loom.Language[DocToken, DocKind] = @loom.Language(
  lexer=Stateless(lex_doc_word),
  parse=parse_doc_words,
  reuse_threshold=2,
)
```

## Further Reading

- [Choosing a Parser](../../docs/api/choosing-a-parser.md) — `parse_once` vs. `@loom.Parser` vs. `@loom_reactive.ReactiveParser`
- [Last-Good Semantic Models](../../docs/api/last-good-semantic-attachment.md) — full `keep_last_good` contract, settlement order, and `EditHistory`
- [Projection Guide](../../docs/api/projection-guide.md) — CST → IR → semantic model projection and `IdentityBaseline`
- [ADR: Last-Good Model API](../../docs/decisions/2026-12-21-last-good-model-api.md) — design rationale for `keep_last_good`
