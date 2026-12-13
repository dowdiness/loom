# ADR: Immutable AST ownership for `ReactiveParser::derive_ast` and `CstFold[Ast]`

**Date:** 2026-12-13
**Status:** Accepted
**Issue:** [#784](https://github.com/dowdiness/loom/issues/784)
**Related:** [#783](https://github.com/dowdiness/loom/issues/783) ([ADR 2026-08-05](2026-08-05-core-collection-ownership-boundary.md)), [#332](https://github.com/dowdiness/loom/issues/332), [#976](https://github.com/dowdiness/loom/issues/976)

## Context

In Loom 1.0 (#976), `Parser` became syntax-only and `ParseSnapshot` exposes exclusively immutable values (`@seam.SyntaxNode`, `@loom.DiagnosticSet` backed by `ReadOnlyArray`, `String`, `Int32`).

However, AST memoization and reactive publication still share `Ast` values by reference across two caches:

1. **`@loom.CstFold[Ast]`** (`loom/cst_fold.mbt`) caches `Ast` values in `HashMap[@seam.CstNode, Ast]` and returns the cached reference on equal-CST subtree reuse.
2. **`@reactive.ReactiveParser::derive_ast`** (`loom/reactive/reactive.mbt`) wraps `fold.fold(snapshot_input.get().syntax)` in `@cells.Derived[Ast]`, which publishes the cached `Ast` by reference and compares `new_ast == old_ast` (`Eq`) for reactive backdating.

If an `Ast` type exposes mutable collections (such as `Array[T]`, `FixedArray[T]`, `Map[K, V]`, `Ref[T]`, or public `mut` fields), an external caller reading `derived.read_or_abort()` can mutate the cached AST in place without a parser transition. That silently corrupts both `Derived[Ast]` and `CstFold[Ast]`'s subtree cache, and breaks reactive backdating (comparing a mutated cache against itself).

### First-Party AST Audit

An audit of all first-party language AST and semantic-document types in `examples/` shows two distinct patterns:

| Language / Type | File | Current Representation | Externally Immutable? |
|---|---|---|---|
| Markdown `Block`, `Inline` | `examples/markdown/ast.mbt` | `pub(all) enum` with `Array[Block]`, `Array[Inline]` | **No** (mutable `Array` payloads) |
| JSON `JsonValue` | `examples/json/ast.mbt` | `pub(all) enum` with `Array[JsonValue]`, `Array[(String, JsonValue)]` | **No** (mutable `Array` payloads) |
| Lambda `Term` | `examples/lambda/ast/ast.mbt` | `pub(all) enum` with `Module(Array[(VarName, Term)], Term)` | **No** (mutable `Array` payload) |
| JSX `JsxNode` | `examples/jsx/ast.mbt` | `pub(all) enum` with `Array[JsxNode]`, `Array[JsxAttr]` | **No** (mutable `Array` payloads) |
| Markdown `MarkdownIR` | `examples/markdown/markdown_ir.mbt` | Opaque `pub struct` (`priv node`) + `MarkdownIRView` + `.copy()` accessors | **Yes** |
| Graph DSL `GraphDoc` | `examples/graph-dsl/graph_doc.mbt` | Opaque `pub struct` (`priv` fields) + `.copy()` accessors | **Yes** |

## Decision

Adopt **value-level immutability by construction** as the ownership contract for `CstFold[Ast]` and `ReactiveParser::derive_ast`:

1. **Contract on `CstFold[Ast]` and `ReactiveParser::derive_ast`**:
   - Keep the existing zero-overhead signatures:
     - `CstFold[Ast]::fold(self, node : @seam.SyntaxNode) -> Ast`
     - `pub fn[Ast : Eq] ReactiveParser::derive_ast(self, fold : @loom.CstFold[Ast]) -> @cells.Derived[Ast]`
   - Explicitly specify that `Ast` values cached in `CstFold[Ast]` or published via `ReactiveParser::derive_ast` **must be externally immutable**: no public variant payload, public field, or public accessor may expose a mutable alias (`Array`, `FixedArray`, `Map`, `Ref`, or `mut` field) reachable from the returned value.
   - Because MoonBit has no language-level `Immutable` marker trait, this is a semantic precondition on the `Ast` type parameter—in the same category as `Eq` equivalence and `Hash` consistency—and is enforced statically on every first-party AST type by construction.

2. **Two Approved Shapes for First-Party ASTs**:
   - **Open algebraic ASTs (`pub(all) enum`)** use MoonBit's built-in **`ReadOnlyArray[T]`** for all sequence payloads instead of `Array[T]`. `ReadOnlyArray[T]` is zero-overhead at read time, has no mutating methods, supports literal/slice/pattern syntax, and implements `Eq`, `Hash`, `Compare`, `Show`, `Debug`, `ToJson`, and `Default`—matching Loom 1.0's own use of `ReadOnlyArray` in `DiagnosticSet`, `LexResult`, `TokenKinds`, `ReuseMeta`, and `IdentityBaseline`.
   - **Invariant-bearing semantic IRs (`pub struct`)** such as `MarkdownIR` and `GraphDoc` remain opaque with `priv` storage and read-only views/accessors (returning either `ReadOnlyArray[T]` or fresh copies).

3. **Semantics of `CstFold` Reuse and Reactive Backdating**:
   - **Equal-CST reuse (`CstFold`)**: Because every cached `Ast` subtree is externally immutable, `CstFold::fold` may safely return cached `Ast` values by reference on `CstNode` cache hits with O(1) cost and zero defensive copying.
   - **Reactive backdating (`Derived[Ast]`)**: Because callers cannot mutate a previously read `Ast` value, `new_ast == old_ast` in `@cells.Derived[Ast]` always compares two uncorrupted snapshots. Structurally identical re-folds (for example, trivia-only edits or edits reverted to an equivalent AST) reliably backdate and suppress downstream recomputation.
   - **Mutable semantic models**: Consumers that intentionally maintain mutable or non-`Eq` semantic state must not pass those values through `derive_ast`; they should subscribe to `syntax_tree()` or use `watch_semantic` (which hands ownership of each accepted model to the watcher).

## Alternatives Rejected

### Explicit Copy Capability (`Ast : Eq + SnapshotCopy` or `clone` callback)

Requiring `derive_ast` or `CstFold` to clone on every read or cache hit was rejected because:

- It turns O(1) cached reads and subtree hits into O(tree size) allocations, defeating structural sharing and violating the non-goal of avoiding unconditional deep cloning on reactive reads.
- It forces genuinely immutable ASTs (`Int`, `String`, `ReadOnlyArray`-backed enums, `MarkdownIR`) to carry boilerplate no-op copy implementations.
- A misimplemented `clone` that returns `self` still leaks mutable aliases, so it provides no stronger compile-time guarantee than value-level immutability while adding API and runtime cost.

### Mandatory Opaque Wrapper for All ASTs

Forbidding `pub(all) enum` ASTs in favor of opaque structs + separate `*View` enums (like `MarkdownIR` / `MarkdownIRView`) was rejected as a universal requirement because simple algebraic ASTs (`JsonValue`, `Term`, `JsxNode`) benefit directly from recursive pattern matching without doubling their type surface, and `ReadOnlyArray[T]` already makes their public enum payloads compile-time immutable.

## Migration Sequence

### Phase 1: Simple First-Party ASTs (Non-Canopy-Blocked)

Migrate open `pub(all) enum` ASTs from `Array[...]` to `ReadOnlyArray[...]`:

1. `examples/json/ast.mbt` (`JsonValue::Array`, `JsonValue::Object`)
2. `examples/lambda/ast/ast.mbt` (`Term::Module`)
3. `examples/jsx/ast.mbt` (`JsxNode::Root`, `JsxNode::Element`, `JsxNode::Fragment`)

Each migration adds a regression test verifying `ReactiveParser::derive_ast` equal-CST reuse and backdating isolation.

### Phase 2: Markdown `Block` / `Inline` and `#332` Coordination

Markdown `Block` and `Inline` (`examples/markdown/ast.mbt`) are consumed by editor projection, source-map, and Canopy integration pipelines:

1. **Relationship to `#332`**: `#332` routes `ProjNode[Block]` construction through `SyntaxNode -> keyed local MarkdownIR -> Block/Inline -> ProjNode[Block]`. Because `MarkdownIR` is already externally immutable, `#332` does not block—and is not blocked by—making `Block` / `Inline` immutable.
2. **Cutover sequence**:
   - Migrate `Block` (`Document`, `Heading`, `Paragraph`, `UnorderedList`, `OrderedList`, `UnorderedListItem`, `OrderedListItem`) and `Inline` (`Bold`, `Italic`, `Link`) payloads from `Array[...]` to `ReadOnlyArray[...]`.
   - Update `examples/markdown` adapters (`block_convert.mbt`, `markdown_ir_block_adapter.mbt`, projection/edit helpers) to construct `ReadOnlyArray` via `ReadOnlyArray::from_array` / `ReadOnlyArray::makei` at node creation.
   - Update Canopy in a paired integration PR to consume `ReadOnlyArray[Block]` / `ReadOnlyArray[Inline]` (read-only indexing, iteration, and slicing remain source-compatible; any call site mutating a projected array constructs a local `Array` explicitly).
3. **Optional follow-up**: `MarkdownIR::children()` and `GraphDoc::nodes()` / `tokens()` may later switch from `Array::copy()` to returning `ReadOnlyArray` directly to eliminate read-time copying without changing their immutability guarantee.

## Impact Summary

- **Core Public API & `.mbti` (`loom`, `loom/reactive`)**: **No breaking signature or `.mbti` changes.** `CstFold[Ast]` and `ReactiveParser::derive_ast` keep their exact signatures, with the immutability contract documented in code and in `docs/api/loom-api-specification.md`.
- **Example Language `.mbti` (`examples/json`, `examples/lambda/ast`, `examples/jsx`, `examples/markdown`)**: Breaking payload type change (`Array[T] -> ReadOnlyArray[T]`) on the 4 audited `pub(all) enum` ASTs, delivered in bounded follow-up implementation PR(s) with paired Canopy migration for Markdown/Lambda/JSX/JSON consumers.
- **Performance**:
  - `derive_ast` reads, `CstFold` cache hits, and `@cells.Derived[Ast]` backdating remain **O(1) zero-copy**.
  - `ReadOnlyArray::from_array` / `ReadOnlyArray::makei` runs only once when a fresh AST node is constructed (not on cache hits or reads), matching the existing allocation profile of `CstNode`, `LexResult`, and `DiagnosticSet`.
- **Testing**:
  - `loom/reactive/reactive_test.mbt` adds a `ReadOnlyArray`-backed AST regression test covering `CstFold` equal-CST reuse and `Derived[Ast]` backdating across trivia-only and structural edits.
  - Each Phase 1 / Phase 2 language migration includes a compile-enforced immutability and reactive backdating regression test.
