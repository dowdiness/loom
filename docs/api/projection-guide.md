# CST Projection Guide

This guide is for language authors who turn a `@seam.SyntaxNode` tree into a
private projection IR and then into a semantic model. The goal is not to add a
query language; it is to make the safe, reviewable projection shape explicit.

## Recommended pipeline

1. Parse with `@loom_reactive.Parser` (reactive) or `@loom.Parser` (imperative):

   ```mbt nocheck
   let source_id = @diagnostic.SourceId("projection-document")
   let parser = @loom_reactive.Parser(source_id, source, my_language)
   // Share parser.runtime() with downstream reactive cells.
   let syntax = parser.syntax_tree().read_or_abort()
   let diagnostics = parser.diagnostics().read_or_abort()
   ```

2. Treat parser diagnostics as a semantic gate. Recovery CSTs are useful for
   editor display, but semantic models should not silently accept syntax the
   parser already marked invalid. In a stateful authoring attachment, publish
   parser diagnostics for the current text immediately while retaining the last
   successful semantic document until projection succeeds again; see the
   [last-good semantic attachment guide](last-good-semantic-attachment.md).
   When attaching a diagnostic to a projected origin, inspect its styled labels
   and select `Primary` spans for the origin's `SourceId`; do not infer a
   location from the diagnostic message or label position.

3. Validate direct CST shape and lower into a private IR owned by the language
   package.

4. Lower the private IR into the public semantic model.

5. Keep recursive traversals explicit. If a projection intentionally walks all
   descendants, write that traversal so reviewers can see the recursive boundary.

## Projecting Embedded-Language Diagnostics

`core/seam` and `core/loom` keep all CST and diagnostic offsets strictly
0-relative to the parsed slice. When mapping diagnostics from an embedded
language back to a host document, use the projection primitives in
`libs/diagnostic`:

- **`@diagnostic.TextProjection`** (`pub(open) trait`): defines `host_source`,
  `map_range_lossy`, and `map_edit_exact`.
- **`@diagnostic.OffsetProjection`**: `#valtype` projection for simple
  contiguous embedded slices `(host_source, base_offset)`.
- **`Diagnostic::project` / `DiagnosticFix::project`**: projects labels and
  fixes onto host coordinates with checked `Int32` overflow and monotonic fix
  validation (`DiagnosticProjectionError`).

## Using generated `*Proj` view accessors

loomgen emits `views.g.mbt` containing typed `*Proj` structs for every `#loom.term`
enum variant targeted by a `#loom.view` annotation. Each struct wraps a
`@seam.SyntaxNode` and exposes named accessor methods that validate direct-child
cardinality using the projection shape helpers.

Each `*Proj` struct implements `@seam.AstView`, so any typed projection accessor
is also a valid `AstView`:

```mbt nocheck
pub impl @seam.AstView for IfExprProj with fn syntax_node(self) { self.node }
```

### Imperative usage

With `@loom.Parser`, inspect `snapshot()`, find the target child, cast, and access:

```mbt nocheck
let source_id = @diagnostic.SourceId("imperative-projection-document")
let parser = @loom.Parser(source_id, source, my_language)
let snapshot = parser.snapshot()
let root = @seam.SyntaxNode(snapshot.cst)
// Pick a specific child by position — exact index depends on your grammar.
let if_child = root.children()[0]
let proj = match IfExprProj::cast(if_child) {
  Some(p) => p
  None => abort("expected IfExpr node")
}

// Access typed child slots with cardinality validation.
match proj.condition() {
  Ok(cond) => lower_condition(cond)
  Err(err) => record_projection_error(err)
}

match proj.then_branch() {
  Ok(body) => lower_body(body)
  Err(err) => record_projection_error(err)
}

// Optional children are nullable.
match proj.else_branch() {
  Ok(Some(alt)) => lower_alternative(alt)
  Ok(None) => ()  // else branch absent
  Err(err) => record_projection_error(err)
}
```

### Reactive usage

With `@loom_reactive.Parser`, attach a `@cells.Derived` cell that casts the
parsed `SyntaxNode` to your `*Proj` type. The cell recomputes whenever the parse
snapshot changes:

```mbt nocheck
let source_id = @diagnostic.SourceId("reactive-projection-document")
let parser = @loom_reactive.Parser(source_id, source, my_language)

let if_view : @cells.Derived[IfExprProj?] = @cells.Derived(
  parser.runtime(),
  fn() {
    let root = parser.syntax_tree().read_or_abort()
    // Find the first child matching IfExpr. Selection logic is
    // language-specific — adjust for your grammar's tree shape.
    root.children().iter().find_map(IfExprProj::cast)
  },
  label="if_view",
)

// Subscribe via Watch or compose further derived cells.
// if_view.read_or_abort() returns IfExprProj? reflecting the current parse.
```

The `parser.runtime()` is shared, so your derived cell lives in the same
dependency graph as the parser's own reactive cells. Use `@cells.Scope`/
`@cells.Watch` to manage the attachment lifecycle (see
[choosing a parser](choosing-a-parser.md) for the ownership contract).

### Accessor return types

Each accessor returns the raw `@seam.SyntaxNode` (or `Array[@seam.SyntaxNode]`
for `#loom.view("target", "name", "zero_or_more")`). The accessor validates
cardinality — missing or duplicate direct children produce a
`ProjectionShapeError` — but does not cast the returned node to a narrower type.
To access children of a typed slot, downcast manually:

```mbt nocheck
let condition = match proj.condition() {
  Ok(node) => node
  Err(err) => return Err(err)
}
let condition_view = match IfConditionProj::cast(condition) {
  Some(v) => v
  None => abort("expected IfCondition — annotation target mismatch")
}
```

This preserves the one-to-many relationship between a `*Proj` accessor and its
callers: the accessor is a shape check, and the caller decides which typed view
to cast the result to. See the [design spec's return-type and deferred-phase sections](../superpowers/specs/2026-06-28-view-framework-consumer-design.md) for the deferred plan to generate typed return types.

### `*Proj` vs hand-written views

`*Proj` structs validate immediate CST shape — they check that a node's direct
children match the expected cardinality by kind. They are the right tool when
your projection mirrors the grammar's surface structure.

Hand-written views (like the lambda example's `LambdaExprView::params()`, which
filters by semantic position rather than child kind) are better when traversal
logic goes beyond direct-child shape — custom filtering, descendant exclusion,
or semantic aggregation belong in a hand-written wrapper.

The two compose naturally: a hand-written view can delegate shape validation to
a `*Proj` for standard slots while adding custom logic for the rest.

## Why insert a private IR?

A CST is concrete and parser-shaped. A semantic model is user-facing and should
not expose recovery placeholders, punctuation tokens, repetition scaffolding, or
parser-local grouping. A private IR gives the language package a place to record
validated structure before committing to semantic meaning.

Use the private IR to make these boundaries clear:

- **CST shape:** direct tokens and direct child nodes are present where the
  grammar says they belong.
- **Recovery policy:** missing tokens, error nodes, and malformed groups become
  explicit private-IR errors instead of accidental defaults.
- **Semantic lowering:** names, literals, and operators are converted after the
  shape is known, not while recursively searching for any matching descendant.

The private IR can be as small as a few private enums or structs near the
conversion code. It does not need to become public API.

## Stable identity across edits

When a semantic model has user-facing leaf IDs, keep a last-good
`@projection.IdentityBaseline` inside the accepted semantic model, and attach
the analysis with `@loom_reactive.Parser::keep_last_good`. After a
successful parse and projection, extract new `@projection.LeafSpan` values in
source order. Then build the next baseline according to the
`@loom_reactive.EditHistory` in the candidate:

```mbt nocheck
let previous = candidate.last_accepted.map(accepted => accepted.model)
let pool = @projection.StringIdPool(
  format=(key, n) => "my-domain:\{key}:\{n}",
  baseline?=previous.map(model => model.baseline),
)
let allocate = (leaf : @projection.LeafSpan[String]) => pool.allocate(leaf)
let baseline = match (previous, candidate.edits) {
  (None, _) => @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
  // Every ChangeSet since the last acceptance, rejected ones included.
  (Some(model), Recorded(edits)) =>
    try! model.baseline.follow_or_rescue(edits, to=leaves[:], allocate~)
  // History lost (replace_source, or exceeding a KeepRecent(n) hard cap):
  // positions say nothing, so match on unique keys only.
  (Some(model), Lost) =>
    model.baseline.rematch_by_unique_key(to=leaves[:], allocate~)
}
```

Build the next baseline only on the `Accept` path. A rejected candidate leaves
the previous accepted model intact, and the next candidate carries every edit
since that acceptance.

- **`follow_or_rescue`** projects each prior range through the edits one at a
  time. It then matches on exact projected range plus key first, and on a
  unique same-key overlap second. Ambiguous cases get fresh IDs rather than a
  deleted leaf's ID.
- **`follow_untouched`** (or `surviving_after` + `reconcile_exact`) enforces
  strict causal survival: any edit hitting a leaf's range retires its ID
  immediately with no overlap rescue or resurrection, with per-key `EdgeEdit`
  rules (`KeepId` vs. `RetireId`).
  - **Allocator lifetime caveat:** seeding `StringIdPool` from only the
    previous accepted baseline prevents collisions with *live* IDs, but can
    still reuse an ID after an accepted deletion followed by a later
    reinsertion. Strict causal consumers that require lifetime-unique IDs must
    carry a monotonic counter or persistent allocator inside their accepted
    `Model`.
- **`rematch_by_unique_key`** ignores ranges. It keeps an ID only when the key
  occurs exactly once on both sides. That suits keys that are semantic
  identities, such as setting names or binding names. For keys that merely
  classify leaves, allocate fresh IDs with `from_leaves` instead.
- **Never pass the `compose()` of the edits.** Composition is right for text,
  but it can map a deleted leaf and a survivor onto the same range.
- **Pair IDs back by index.** The returned `baseline.leaves` follow the order
  of `to`. To put IDs back onto your domain items, extract the leaves in the
  same order as the items and pair them by index.

For malformed current input, do not replace the baseline. Retain it with the
last-good semantic document and use it when projection recovers; see the
[last-good semantic model guide](last-good-semantic-attachment.md).

## Direct shape queries

Projection code should prefer the explicit direct-child helper names when it is
checking the immediate shape of a syntax node:

| Intent | Prefer | Notes |
|---|---|---|
| First direct token of a kind | `node.token_of_kind(kind)` | Use for singleton slots such as an identifier, literal token, keyword flag, or opening fence. |
| Exactly one direct token of a kind | `node.token_query(kind).required(message=...)` | Use when absence or duplication is a projection error. |
| Optional direct token of a kind | `node.token_query(kind).optional(message=...)` | Use when zero or one is valid, but duplicates are malformed. |
| No direct tokens of a kind | `node.token_query(kind).expect_none(message=...)` | Use for disallowed punctuation such as a comma in a single-argument slot. |
| All direct tokens of a kind | `node.tokens_of_kind(kind)` / `node.token_query(kind).required_many(message=...)` | Use when repetition makes multiple same-kind tokens legal at the same level. |
| Direct child nodes of a kind | `node.child_of_kind(kind)` / `node.children_of_kind(kind)` | Use when the grammar has singleton or repeated child nodes of one kind. |
| Cardinality-checked direct child nodes | `node.child_query(kind)` with `.required(...)`, `.optional(...)`, `.expect_none(...)`, `.required_many(...)` | Use when missing or duplicate child nodes should become projection errors. |
| Ordered direct node/token zipper | `node.nodes_and_tokens()` | Use when the direct sequence matters, such as binary operator + operand pairs. |

The direct-visible-child contract is:

- `RepeatGroup` nodes are transparent, so repeated grammar elements appear as
  direct siblings.
- Ordinary nested nodes are not searched.
- `elements()`, `children()`, `direct_tokens()`, `child_of_kind()`, and `token_of_kind()`
  all operate on direct children only.

`token_text(kind)` is a display-oriented convenience for typed views and JSON
presentation where an empty string is an acceptable fallback. Do not use it for
semantic validation: a missing identifier slot and a present zero-length token
both become `""`. For semantic projection, keep the `Option` from
`token_of_kind` and choose an explicit error branch.

## Example: direct token slot

For a JSON member, the key must be a direct `StringToken` on the member node. A
recursive search would be wrong: `{ : "value" }` must not borrow the value token
as the missing key.

```mbt nocheck
let key_text = match member.token_of_kind(StringToken) {
  Some(tok) => tok.text()
  None => "" // or a private-IR error variant
}
```

For stronger error reporting, either branch into a private IR variant or use a
cardinality helper that preserves the projection-owned message:

```mbt nocheck
let key = member.token_query(StringToken).required(
  message="JSON member requires exactly one direct string key",
) catch {
  @seam.ProjectionShapeError(message~, ..) =>
    return MemberIr::MalformedMember(message~)
}
```

```mbt nocheck
enum MemberIr {
  Member(key~ : String, value~ : ValueIr)
  MalformedMember(message~ : String)
}
```

## Example: direct node/token sequence

Binary expressions often need the direct child nodes and direct operator tokens
in source order. `nodes_and_tokens()` is still direct-shape style: it partitions
the node's direct visible children rather than searching descendants.

```mbt nocheck
let (operands, tokens) = node.nodes_and_tokens()
let ops : Array[Bop] = []
for tok in tokens {
  if tok.kind() == PlusToken.to_raw() {
    ops.push(Bop::Plus)
  } else if tok.kind() == MinusToken.to_raw() {
    ops.push(Bop::Minus)
  }
}
```

Use this style when child-node order and token order must be interpreted
together. If the conversion starts needing arbitrary descendant lookups, split
that into a named recursive helper and document why recursion is intended.

## Anti-pattern: recursive token search for validation

Do not validate an immediate argument slot by asking whether any descendant token
exists. For example, a method-call projection that accepts `.fast(2)` should not
accept `.fast(slow(2))` just because the nested callback contains a
`NumberToken`.

```mbt nocheck
// Preferred: the number must be a direct argument token on this node.
match call.token_of_kind(NumberToken.to_raw()) {
  Some(n) => lower_number(n)
  None => report_shape_error(call)
}
```

If a recursive query helper is added in the future, its name should make
recursion visible, such as `descendant_*` or `recursive_*`. Until then, write the
recursive walk directly.

## Projection review checklist

Before shipping projection code, check:

- Does each semantic slot use `child_of_kind`, `token_of_kind`, `required_*`,
  `optional_*`, `nth_child`, `first_child`, `nodes_and_tokens`, or another
  direct-child helper?
- Are parser diagnostics checked before producing a trusted semantic model?
- If the projection is stateful, does malformed parser or projection state retain
  the last-good semantic document instead of replacing it?
- Are missing direct tokens and missing direct children represented explicitly,
  rather than converted to a successful semantic default?
- Are recursive walks named and localized so reviewers can tell they are
  intentional?
- Do tests include nested invalid shapes that would have passed if the code used
  a recursive descendant search?

See [ADR 2026-05-25](../decisions/2026-05-25-direct-cst-projection-queries.md)
for the decision behind direct-child projection queries and cardinality helpers.
