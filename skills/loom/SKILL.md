---
name: loom
description: Use when writing or reviewing MoonBit code against the `dowdiness/loom` framework — constructing parsers with `new_parser`, updating `Parser` via `apply_edit`/`set_source`, attaching downstream `@incr.Derived` pipelines to `parser.runtime()`, or preserving semantic projection IDs with `@projection.IdentityBaseline` inside a `@loom_reactive.LastGood` (`keep_last_good`). Catches recurring mistakes such as constructing `@incremental.ImperativeParser` inside a reactive closure, advancing identity baselines before semantic lowering succeeds, or tracking IDs through a composed `ChangeSet` instead of ordered steps.
---

# loom

Reference for the canonical `@loom` parser-construction and authoring-projection
surface. Adapt to context — these are patterns the project consistently uses,
not enforcement rules.

Citation paths in this skill are repo-relative to **this repo**
(`dowdiness/loom`) unless explicitly qualified with a sister repo
(`dowdiness/canopy: …` for the umbrella monorepo's docs). The `loom`
parser-framework package itself lives at `loom/src/`; the lambda example at
`examples/lambda/`.

## When to Use

Parser/reactive triggers: `@loom_reactive.Parser`, `@loom.Parser`,
`@incremental.ImperativeParser`, `apply_edit`, `set_source`, `syntax_tree`,
`parser.runtime()`, `Grammar`, `<lang>_grammar`, `ParserContext`,
`separated_list`, or any code building a parser inside a reactive closure.

Projection-identity triggers: `@projection.IdentityBaseline`, `LeafSpan`,
`IdentifiedLeaf`, `StringIdPool`, `follow_or_rescue`, `follow_untouched`, `rematch_by_unique_key`,
`@loom_reactive.LastGood`, `keep_last_good`, `EditHistory`, `edits_between`, stable IDs,
last-good semantic projection, or malformed input recovery.

Sister skill: **incr** — for the GC anchor / `.get_or_abort()` vs
`.read_or_abort()` conventions that downstream pipelines attached to a parser
need.

## The Big One: Don't Reach Past `Parser[Ast]`

`@incremental.ImperativeParser` is the low-level engine. `@loom.Parser[Ast]` is
the unified wrapper that owns one engine and publishes its state as read-only
`@incr.Derived` views (`source`, `syntax_tree`, `ast`, `diagnostics`,
`snapshot`) so downstream consumers can subscribe.

**Constructing `@incremental.ImperativeParser::new` inside a Derived/Memo body
throws away all incremental state on every re-eval.** Every recompute allocates
a fresh engine and full-parses from scratch — defeating the entire point of an
incremental parser. The unified `Parser[Ast]` owns the engine across re-evals
and only the engine's *output* flows through the reactive graph.

```moonbit
// ❌ Allocates a new ImperativeParser on every recompute.
//    Full parse each time. No incremental reuse possible.
let bad = scope.derived(fn() {
  let p = @incremental.ImperativeParser::new(
    source_id,
    source_input.get(),
    lang,
  )
  p.parse().syntax
})

// ✅ Engine lives outside the reactive graph; views are Derived cells.
let source_id = @loom.SourceId("workspace-document")
let parser = @loom.new_parser(source_id, initial_source, grammar)
let syntax = parser.syntax_tree()    // -> @incr.Derived[@seam.SyntaxNode]
let derived = scope.derived(
  fn() { extract_facts(syntax.get_or_abort()) },
  label="facts",
)
// To advance: parser.apply_edit(edit, new_source) or
//             parser.set_source(new_source).
```

**Don't call `@incremental.ImperativeParser::new` directly in user code.** The
two sanctioned entry points are:

- `@loom_reactive.Parser(source_id, source, language, runtime?)` — the default. Use
  this for every reactive / attached pipeline AND for one-shot tests where you
  would otherwise want a throwaway parser. The reactive wrapping cost is not
  interesting in a test, and the call site stays liftable into a real reactive
  context without rewiring.
- `@loom.Parser(source_id, source, language)` — use only when you
  intentionally need the non-reactive engine without the input/derived layer:
  engine fuzz tests, differential tests against the unified parser, performance
  probes targeting the engine, one-shot batch tools, or subsystems that own
  their own runtime lifecycle and cannot accept a caller-supplied `Runtime`.

## Quick Reference

| Goal | Call | Notes |
|------|------|-------|
| Build a unified, incr-integrated parser | `@loom_reactive.Parser(source_id, source, language, runtime?)` | Returns `@loom_reactive.Parser`. Pass `runtime~` to join an existing graph; omit for a fresh `Runtime` owned by the parser. |
| Build the raw engine (rarely needed in user code) | `@loom.Parser(source_id, source, language)` | Intentional non-reactive engine cases only: engine tests/probes, batch tools, or runtime-lifecycle constraints — not a general "skip the wrapper" escape hatch. |
| Get the parser's stable source identity | `parser.source_id()` | `-> @loom.SourceId`; unchanged by `apply_edit` and `set_source`. |
| Get the reactive source text view | `parser.source()` | `-> @incr.Derived[String]` |
| Get the reactive syntax tree view | `parser.syntax_tree()` | `-> @incr.Derived[@seam.SyntaxNode]` |
| Get the reactive AST view | `parser.ast()` | `-> @incr.Derived[Ast]`; current recovered AST, not a last-good semantic document. |
| Get the reactive diagnostics view | `parser.diagnostics()` | `-> @incr.Derived[@core.DiagnosticSet]` |
| Get the reactive full snapshot cell | `parser.state()` | `-> @incr.Derived[@loom.ParseSnapshot]` |
| Get a non-reactive point-in-time snapshot | `parser.snapshot()` | `-> @loom.ParseSnapshot` (cross-runtime safe) |
| Advance the parser incrementally | `parser.apply_edit(edit, new_source)` | Uses CST-node-level reuse through the engine; publishes one coherent snapshot inside `Runtime::batch`. |
| Replace source wholesale | `parser.set_source(new_source)` | Full reparse, discards incremental state; identical source is a no-op. |
| Reach the underlying `Runtime` | `parser.runtime()` | Use to root a `Scope` for downstream attachments. |
| One-shot parse in a test | `let p = @loom.new_parser(source_id, s, g); p.syntax_tree().read_or_abort()` | Throwaway parser is fine when you don't need to advance it. Prefer direct `Derived::read_or_abort()` over legacy `rt.read(...)`. |

## Grammar Reference (Lambda Example)

The lambda example exposes a public grammar handle:

```moonbit
let source_id = @loom.SourceId("lambda-document")
let parser = @loom.new_parser(source_id, source, @lambda.lambda_grammar)
let typed = attach_typecheck(parser)
let callers = CallersPipeline::CallersPipeline(
  parser.runtime(),
  parser.syntax_tree(),
)
```

JSON and Markdown examples follow the same shape — each exposes a public
`<lang>_grammar` value.

## Grammar-Author List Parsing

Use `ParserContext::separated_list(element_kind, separator, parse_element,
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

Canonical references: `loom/src/core/parser.mbt`,
`loom/src/core/parser_wbtest.mbt`, `examples/json/src/cst_parser.mbt`, and
`examples/json/src/error_recovery_test.mbt`.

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
  parser : @loom.Parser[@ast.Term],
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

Canonical references: `examples/lambda/src/typed_parser.mbt` and
`examples/lambda/src/callers/callers.mbt`.

## One-Shot Parsing (Tests, Pure Extraction)

For tests or helpers that just need to parse a string and walk the tree once, a
throwaway `@loom.Language::parse_once` is idiomatic — you
don't have to construct an `ImperativeParser` manually.

```moonbit
test "extract callers from snippet" {
  let source_id = @loom.SourceId("callers-test-document")
  let parser = @loom.new_parser(source_id, source, @lambda.lambda_grammar)
  let syntax = parser.syntax_tree().read_or_abort()
  let (defs, calls) = extract_facts(syntax)
  // ... assertions
}
```

Why this over `@incremental.ImperativeParser::new` + `parse()`: you get the same
syntax tree, fewer raw-API touchpoints, and the helper can be lifted into a real
reactive context later without rewiring.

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

`parser.source()`, `parser.syntax_tree()`, `parser.ast()`, and
`parser.diagnostics()` are **current parse state** and advance on every parser
update. A last-good semantic document is downstream state. Gate semantic
projection on parser diagnostics plus projection/lowering success; do not make
`parser.ast()` stand in for a last-good semantic model.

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

- About to write `@incremental.ImperativeParser` anywhere in user code that isn't
  the loom framework itself → reach for `@loom_reactive.Parser` or
  `@loom.Parser` instead.
- Building a parser inside a `scope.derived` / `scope.memo` closure → stop,
  hoist it.
- New `Runtime::new()` in code that already has a parser in scope → use
  `parser.runtime()` instead.
- About to read `parser.ast()` for a semantic layer that must gate on diagnostics
  or retain last-good state → use `parser.syntax_tree()` + diagnostics gating.
- About to advance an `IdentityBaseline` on a failed parse, failed projection,
  or failed lowering path → retain last-good state instead.
- About to implement a hand-rolled comma/list recovery loop in a grammar → check
  whether `ParserContext::separated_list` with `element_start` and, if needed,
  `wrap_element=false` already covers it.
- About to implement custom projection-ID realignment downstream → check
  `IdentityBaseline::follow_or_rescue`, `follow_untouched`, and `rematch_by_unique_key` first.

## Canonical Files to Cite (Verify Before Asserting)

- `loom/src/pipeline/parser.mbt` — `Parser[Ast]` definition; public parser
  methods return `@incr.Derived` views and updates batch one coherent snapshot.
- `loom/src/factories.mbt` — source-aware `new_parser`, `new_syntax_parser`, and
  `new_imperative_parser` signatures.
- `loom/src/core/parser.mbt` — `ParserContext::separated_list` contract,
  including missing-separator recovery and wrapper-free mode.
- `loom/src/core/parser_wbtest.mbt` — whitebox coverage for separated-list
  shape, missing-separator recovery, wrapper-free placeholders, and reuse.
- `examples/json/src/cst_parser.mbt` and `examples/json/src/error_recovery_test.mbt` —
  in-repo wrapper-free `separated_list` adopter and CST-shape guards.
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
- `examples/lambda/src/typed_parser.mbt` — canonical parser-attached pipeline
  (`Scope` + `Derived` + `Watch` + `dispose`).
- `examples/lambda/src/callers/callers.mbt` — second parser-attached pipeline and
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
