---
name: loom
description: Use when writing or reviewing MoonBit code against the `dowdiness/loom` framework (Loom 1.0) — constructing parsers with `@loom.Parser` or `@loom_reactive.Parser` from a `@loom.Language`, updating via `apply_changes`/`replace_source`, attaching downstream `@incr.Derived` pipelines to `parser.runtime()`, or preserving semantic projection IDs with `@projection.IdentityBaseline` inside a `@loom_reactive.LastGood` (`keep_last_good`). Catches recurring mistakes such as constructing a parser inside a reactive closure, advancing identity baselines before semantic lowering succeeds, or tracking IDs through a composed `ChangeSet` instead of ordered steps.
---

# loom

Reference for the canonical `@loom` parser-construction and authoring-projection
surface. Adapt to context — these are patterns the project consistently uses,
not enforcement rules.

Citation paths in this skill are repo-relative to **this repo**
(`dowdiness/loom`) unless explicitly qualified with a sister repo
(`dowdiness/canopy: …` for the umbrella monorepo's docs). The `loom`
parser-framework package lives at `core/loom/`, the reactive layer at
`core/reactive/`, and the lambda reference grammar at `grammars/lambda/`.

## When to Use

Parser/reactive triggers: `@loom_reactive.Parser`, `@loom.Parser`,
`apply_changes`, `replace_source`, `syntax_tree`,
`parser.runtime()`, `@loom.Language`, `<lang>_language`, `SyntaxContext`,
`separated_list`, or any code building a parser inside a reactive closure.

Projection-identity triggers: `@projection.IdentityBaseline`, `LeafSpan`,
`IdentifiedLeaf`, `StringIdPool`, `follow_or_rescue`, `follow_untouched`, `rematch_by_unique_key`,
`@loom_reactive.LastGood`, `keep_last_good`, `EditHistory`, `edits_between`, stable IDs,
last-good semantic projection, or malformed input recovery.

Sister skill: **incr** — for the GC anchor / `.get_or_abort()` vs
`.read_or_abort()` conventions that downstream pipelines attached to a parser
need.

## The Big One: Keep `Parser` Outside Reactive Closures

`@loom.Parser` is the non-reactive incremental engine. `@loom_reactive.Parser` wraps
one engine and publishes its state as read-only `@incr.Derived` views (`source`,
`syntax_tree`, `diagnostics`, `state`) so downstream consumers can subscribe.

**Constructing `@loom.Parser` inside a Derived/Memo body throws away all
incremental state on every re-eval.** Every recompute allocates a fresh engine and
full-parses from scratch — defeating incremental reuse. Keep the parser outside
the reactive graph and let only its *outputs* flow through derived cells.

```moonbit
// ❌ Allocates a new Parser on every recompute. No incremental reuse possible.
let bad = scope.derived(fn() {
  let p = @loom.Parser(source_input.get(), lang, source_id~)
  p.snapshot().syntax
})

// ✅ Engine lives outside the reactive graph; views are Derived cells.
let source_id = @diagnostic.SourceId("workspace-document")
let parser = @loom_reactive.Parser(initial_source, lang, source_id~)
let syntax = parser.syntax_tree()    // -> @incr.Derived[@seam.SyntaxNode]
let derived = scope.derived(
  fn() { extract_facts(syntax.get_or_abort()) },
  label="facts",
)
// To advance: parser.apply_changes(changes) or
//             parser.replace_source(new_source).
```

The two sanctioned entry points are:

- `@loom_reactive.Parser(source, language, source_id~, runtime?)` — the default
  for reactive and attached pipelines.
- `@loom.Parser(source, language, source_id~)` — the non-reactive incremental
  engine for batch tools, fuzz/differential tests, performance probes, or
  subsystems that manage their own runtime lifecycle.

## Quick Reference

| Goal | Call | Notes |
|------|------|-------|
| Build a unified, incr-integrated parser | `@loom_reactive.Parser(source, language, source_id~, runtime?)` | Returns `@loom_reactive.Parser`. Pass `runtime~` to join an existing graph; omit for a fresh `Runtime` owned by the parser. |
| Build the non-reactive engine | `@loom.Parser(source, language, source_id~)` | For batch tools, engine tests/probes, or subsystems owning their runtime lifecycle. |
| Get the parser's stable source identity | `parser.source_id()` | `-> @diagnostic.SourceId`; unchanged by `apply_changes` and `replace_source`. |
| Get the reactive source text view | `parser.source()` | `-> @incr.Derived[String]` |
| Get the reactive syntax tree view | `parser.syntax_tree()` | `-> @incr.Derived[@seam.SyntaxNode]` |
| Get the reactive diagnostics view | `parser.diagnostics()` | `-> @incr.Derived[@loom.DiagnosticSet]` |
| Get the reactive full snapshot cell | `parser.state()` | `-> @incr.Derived[@loom.ParseSnapshot]` |
| Get a non-reactive point-in-time snapshot | `parser.snapshot()` | `-> @loom.ParseSnapshot` (cross-runtime safe) |
| Advance the parser incrementally | `parser.apply_changes(changes)` | Uses CST-node-level reuse through the engine; publishes one coherent snapshot inside `Runtime::batch`. |
| Replace source wholesale | `parser.replace_source(new_source)` | Full reparse, discards incremental state; identical source is a no-op. |
| Reach the underlying `Runtime` | `parser.runtime()` | Use to root a `Scope` for downstream attachments. |
| One-shot parse in a test | `let p = @loom.Parser(s, lang, source_id~); p.snapshot().syntax` | Prefer `Language::parse_once` or a throwaway `@loom.Parser` when you do not need reactivity. |

## Grammar Reference (Lambda Example)

The lambda grammar exposes a public `@loom.Language` value:

```moonbit
let source_id = @diagnostic.SourceId("lambda-document")
let parser = @loom_reactive.Parser(source, @lambda.lambda_language, source_id~)
let typed = @lambda.attach_typecheck(parser)
let callers = CallersPipeline::CallersPipeline(
  parser.runtime(),
  parser.syntax_tree(),
)
```

Other grammars in `grammars/` follow the same `@loom.Language` pattern.

## Grammar-Author List Parsing

Use `SyntaxContext::separated_list` (when available on the grammar helper layer) or the grammar's list combinator for `(element_kind, separator, parse_element,
element_start?, wrap_element?)` for separator-delimited list bodies when the
caller owns the open/close delimiters.

- `parse_element` returns `true` iff it consumed or emitted an element body;
  `false` means no element starts here and must not consume.
- In default wrapped mode, each parsed slot is retroactively wrapped in
  `element_kind` and can hit combinator-level reuse, mirroring `ctx.node`.
- Pass non-consuming `element_start` when a missing separator should recover as
  an inserted zero-width error placeholder plus `expected separator`, then parse
  the next slot.
- Use `wrap_element=false` only when the element parser already emits the
  desired CST node shape (JSON values/members are the reference). In this mode,
  empty slots emit the placeholder directly and element reuse must live inside
  `parse_element`, usually via `ctx.node`.
- Keep malformed-element recovery inside `parse_element`; `separated_list` only
  owns separator/empty-slot recovery.

Canonical references: `core/loom/syntax_context.mbt`,
`grammars/json/cst_parser.mbt`, and
`grammars/json/error_recovery_test.mbt`.

## Attaching Downstream Pipelines

When deriving a pipeline from a parser, share its runtime so the dependency
graph stays connected, and follow the **incr** skill's GC-anchor template
(`Scope` + persistent `Watch` + `dispose`).

```moonbit
pub(all) struct MyAttachment {
  scope : @incr.Scope
  watch : @incr.Watch[Result]
}

pub fn attach_my_thing(
  parser : @loom_reactive.Parser,
) -> MyAttachment {
  let rt = parser.runtime()                  // ← share the runtime
  let scope = @incr.Scope::new(rt)
  let derived = scope.derived(
    fn() { do_work(parser.syntax_tree().get_or_abort()) },
    label="derived",
  )
  let watch = scope.add_watch(derived.watch())
  { scope, watch }
}
```

Inside a `scope.derived` closure, read parser views with `.get_or_abort()` (or
`.get()` if graceful cycle handling is intentional). Outside the graph, use
`.read_or_abort()` or a persistent `Watch`. Do not call `rt.read(...)` inside a
tracked closure.

Canonical references: `grammars/lambda/typed_parser.mbt` and
`grammars/lambda/callers/callers.mbt`.

## One-Shot Parsing (Tests, Pure Extraction)

For tests or helpers that just need to parse a string and walk the tree once, a
throwaway `@loom.Language::parse_once` is idiomatic — you
don't have to construct an `ImperativeParser` manually.

```moonbit
test "extract callers from snippet" {
  let source_id = @diagnostic.SourceId("callers-test-document")
  let parser = @loom.Parser(source, @lambda.lambda_language, source_id~)
  let syntax = parser.snapshot().syntax
  let (defs, calls) = extract_facts(syntax)
  // ... assertions
}
```

## Stable Projection Identity Helpers

Use these when a semantic/authoring projection has public leaf IDs that should
survive edits and malformed intermediate input. Loom supplies the reusable
identity alignment policy; downstream code still owns the semantic document,
projection diagnostics, public ID type, and allocator.

Keep a `@projection.IdentityBaseline[Key, Id]` inside the model your analyzer
accepts with `parser.keep_last_good(analyze)`. The parser runs `analyze` on
every edit and hands it a `@loom_reactive.Candidate`: `snapshot`, `last_accepted`,
and `edits : @loom_reactive.EditHistory`. Pick the identity policy from the edits:

```moonbit
let previous = candidate.last_accepted.map(accepted => accepted.model)
let baseline = match (previous, candidate.edits) {
  (None, _) => @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
  // Every ChangeSet since the last acceptance (rejected ones included):
  // follow ranges through them one by one (`follow_or_rescue` for heuristic
  // overlap rescue, or `follow_untouched` for strict causal survival).
  (Some(model), Recorded(edits)) =>
    try! model.baseline.follow_or_rescue(edits, to=leaves[:], allocate~)
  // History lost (replace_source, or exceeding a KeepRecent(n) hard cap):
  // positions say nothing; keep IDs only for keys unique on both sides.
  (Some(model), Lost) =>
    model.baseline.rematch_by_unique_key(to=leaves[:], allocate~)
}
```

For string IDs, `@projection.StringIdPool(format=..., baseline=old_baseline)`
allocates fresh IDs that never collide with the old baseline's IDs.

Rules:

- Build the next baseline only on the `Accept` path. A rejected candidate must
  leave the previous accepted model intact; the next candidate carries every
  edit since that acceptance.
- Never pass the `compose()` of the edits to `follow_or_rescue` or `follow_untouched`. Composition can
  place a deleted leaf and a survivor on the same range.
- There is no implicit text-diff fallback. Handle `Lost` explicitly, and never
  let a repeated key or a stale position transfer a deleted leaf's ID.
- Read `last_good.state()`; never add a settle call. The parser settles on
  every edit. Lexers, grammars, analyzers and reactive listeners must not edit,
  attach to, or detach from that parser while it updates; doing so aborts.
- `@loom_reactive.Parser::edits_between(from~, to~)` requires both snapshots to come
  from the same parser. It returns `Lost` for a foreign `source_id`, but it
  cannot tell apart parsers that share a `SourceId`.

## Current Diagnostics vs Last-Good Semantics

`parser.source()`, `parser.syntax_tree()`, and `parser.diagnostics()` are
**current parse state** and advance on every parser update. A last-good semantic
document is downstream state. Gate semantic projection on parser diagnostics plus
projection/lowering success.

If current input is parser-invalid or projection-invalid, publish diagnostics for
the current text, retain the last-good semantic document/baseline, and only
advance identity state on a later successful projection.

## Source Identity and Diagnostic Labels

Every parser is constructed with a caller-owned `SourceId`. Allocate or receive
that identity at the document/provider boundary, keep it stable across edits to
the same source, and use a different identity for a different source. Never
derive it from source text, a diagnostic message, a list position, or another
presentation artifact.

`DiagnosticOrigin` is producer identity (parser, lexer, rename, and so on), not
source-file identity. Locations live on `DiagnosticLabel` values: each label has
a `LabelStyle` (`Primary` or `Secondary`), a `SourceSpan`, and an optional label
message. `SourceSpan` combines a `SourceId` with a validated, half-open UTF-16
code-unit `TextRange`. A diagnostic can carry multiple labels from multiple
sources; consumers must select by source identity and style rather than infer a
location from ordering or message text.

## Common Mistakes

| Mistake | Symptom | Fix |
|---------|---------|-----|
| `@incremental.ImperativeParser::new` inside `scope.derived(fn() { ... })` / `scope.memo(...)` | Every recompute does a full parse; "incremental" is theatre | Hoist the parser out, expose `parser.syntax_tree()`, use `.get_or_abort()` inside the Derived |
| Building a new `Runtime` for a downstream pipeline rooted on a parser | Two disconnected graphs; gc/batch don't reach the parser's interior cells | Use `parser.runtime()` to share |
| Reading parser views with `rt.read(...)` inside a Derived body | One-shot observer overhead and wrong read semantics | Use `.get_or_abort()` inside tracked closures |
| Storing a downstream Derived without a persistent Watch/Observer | `Runtime::gc()` can sweep the chain | Store a `Scope` and `Watch`; dispose the scope explicitly |
| Advancing an `IdentityBaseline` after parse success but before projection/lowering success | Failed semantic lowering can replace the last-good baseline | Build the next baseline only on the `Verdict::Accept` path |
| Projecting IDs through a composed `ChangeSet`, or positionally after `replace_source` | A deleted leaf's ID moves to a survivor that now occupies its old range | Use `follow_or_rescue` / `follow_untouched` for `EditHistory::Recorded` and an explicit policy such as `rematch_by_unique_key` for `Lost` |
| `separated_list` `element_start` consumes input or is broader than `parse_element` | Noisy recovery or dropped element structure | Keep `element_start` pure lookahead and aligned with the next valid element start |
| Migrating a flat existing grammar to `separated_list` without checking wrappers | Extra wrapper nodes can break CST projections | Use default wrapped mode for new list shapes; use `wrap_element=false` when existing element parsers own the node shape |

## Red Flags — Pause and Verify

- About to construct `@loom.Parser` inside a `scope.derived` / `scope.memo` closure → hoist it outside the reactive graph and subscribe to `@loom_reactive.Parser` views instead.
- Building a parser inside a `scope.derived` / `scope.memo` closure → stop,
  hoist it.
- New `Runtime::new()` in code that already has a parser in scope → use
  `parser.runtime()` instead.
- About to read `parser.ast()` for a semantic layer that must gate on diagnostics
  or retain last-good state → use `parser.syntax_tree()` + diagnostics gating.
- About to advance an `IdentityBaseline` on a failed parse, failed projection,
  or failed lowering path → retain last-good state instead.
- About to implement a hand-rolled comma/list recovery loop in a grammar → check existing helpers in `core/loom/syntax_context.mbt` and `grammars/json/cst_parser.mbt` first.
- About to implement custom projection-ID realignment downstream → check
  `IdentityBaseline::follow_or_rescue`, `follow_untouched`, and `rematch_by_unique_key` first.

## Canonical Files to Cite (Verify Before Asserting)

- `core/reactive/reactive.mbt` — `@loom_reactive.Parser` definition; public
  methods return `@incr.Derived` views and updates batch one coherent snapshot.
- `core/loom/pkg.generated.mbti` — `@loom.Language`, `@loom.Parser`, and
  `@loom.SyntaxContext` signatures.
- `core/loom/syntax_context.mbt` — grammar-author parsing context contract.
- `grammars/json/cst_parser.mbt` and `grammars/json/error_recovery_test.mbt` —
  in-repo JSON parser and error-recovery CST-shape guards.
- `docs/decisions/2026-06-11-separated-list-boundary-model.md` — ADR for the
  shared separated-list boundary model.
- `core/loom/projection/projection.mbt` — `LeafSpan`, `IdentifiedLeaf`,
  `IdentityBaseline` (`follow_or_rescue`, `follow_untouched`, `surviving_after`, `reconcile_exact`, `rematch_by_unique_key`), and
  `StringIdPool`.
- `core/reactive/last_good.mbt` — `keep_last_good`, `LastGood`,
  `Candidate`, `Verdict`, `ModelState`, and `EditHistory`;
  `core/reactive/reactive.mbt` — `@loom_reactive.Parser::edits_between`.
- `docs/api/projection-guide.md#stable-identity-across-edits` — public guidance
  for identity baselines inside a `LastGood` model.
- `docs/api/last-good-semantic-attachment.md` — state policy for current parser
  diagnostics plus retained last-good semantic documents.
- `docs/api/api-contract.md#projection-identity-helpers` — API stability table.
- `docs/decisions/2026-05-29-stable-semantic-projection-identity.md` — ADR for
  stable projection identity and tracker follow-up (#177).
- `grammars/lambda/typed_parser.mbt` — canonical parser-attached pipeline
  (`Scope` + `Derived` + `Watch` + `dispose`).
- `grammars/lambda/callers/callers.mbt` — second parser-attached pipeline and
  source-projection example.
- `CLAUDE.md` — package map, ADR pointer for the unified parser (ADR
  2026-04-17), and Stage 6 history.

If any file has moved, update the skill — paths drift faster than the patterns
do.

## Related Memories

- `feedback_api_misuse_pattern.md` — names the specific
  `ImperativeParser`-in-Memo miss this skill exists to prevent.
- `project_parser_unification_research.md` — ADR + migration history for the
  unified `Parser[Ast]`.
- `project_callers_prototype.md` — Tier 0 projection built correctly against
  `Parser[Ast]`.
- `project_loom_incremental_reuse_contract.md` — parser/CST reuse contract and
  API-hardening history.

## Out of Scope

- The lower-level `seam` CST storage/event API (`@seam.CstNode`, `CstToken`,
  `EventBuffer`, source-span backing strings, parser-owned reuse rebase hooks).
  Projection code may use `@seam.SyntaxNode` navigation, but source-span/event
  details have their own conventions — read `seam/` docs/API before changing
  them.
- Defining a new language. See
  `dowdiness/canopy: docs/development/ADDING_A_LANGUAGE.md` for the dedicated
  walkthrough (the umbrella monorepo's docs, not this repo).
