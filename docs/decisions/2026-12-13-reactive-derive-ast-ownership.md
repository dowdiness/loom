# ADR: Immutable AST ownership for `ReactiveParser::derive_ast` and `CstFold[Ast]`

**Date:** 2026-12-13
**Status:** Accepted
**Issue:** [#784](https://github.com/dowdiness/loom/issues/784)
**Related:** [#783](https://github.com/dowdiness/loom/issues/783) ([ADR 2026-08-05](2026-08-05-core-collection-ownership-boundary.md)), [#332](https://github.com/dowdiness/loom/issues/332), [#976](https://github.com/dowdiness/loom/issues/976)

## Context

In Loom 1.0 (#976), `Parser` became syntax-only and `ParseSnapshot` exposes exclusively immutable values (`@seam.SyntaxNode`, `@loom.DiagnosticSet` backed by `ReadOnlyArray`, `String`, `Int32`).

However, AST memoization and reactive publication share `Ast` values by reference across two caches:

1. **`@loom.CstFold[Ast]`** (`loom/cst_fold.mbt`) caches `Ast` values in `HashMap[@seam.CstNode, Ast]` and returns the cached reference on equal-CST subtree reuse.
2. **`@reactive.ReactiveParser::derive_ast`** (`loom/reactive/reactive.mbt`) wraps `fold.fold(syntax_view.read_or_abort().cst_node())` in `@cells.Derived[Ast]`, which publishes the cached `Ast` by reference and compares `new_ast == old_ast` (`Eq`) for reactive backdating.

If an `Ast` type exposes mutable collections (such as `Array[T]`, `FixedArray[T]`, `Map[K, V]`, `Ref[T]`, or public `mut` fields), an external caller reading `derived.read_or_abort()` can mutate the cached AST in place without a parser transition. That silently corrupts both `Derived[Ast]` and `CstFold[Ast]`'s subtree cache, and breaks reactive backdating (comparing a mutated cache against itself).

### First-Party AST Audit

| Language / Type | File | Current Collection Representation | Target State |
|---|---|---|---|
| Markdown `Block`, `Inline` | `examples/markdown/ast.mbt` | Mutable `Array[Block]`, `Array[Inline]` | `ReadOnlyArray[Block]`, `ReadOnlyArray[Inline]` |
| JSON `JsonValue` | `examples/json/ast.mbt` | Mutable `Array[JsonValue]`, `Array[(String, JsonValue)]` | `ReadOnlyArray[JsonValue]`, `ReadOnlyArray[(String, JsonValue)]` |
| Lambda `Term` | `examples/lambda/ast/ast.mbt` | Mutable `Module(Array[(VarName, Term)], Term)` | `Module(ReadOnlyArray[(VarName, Term)], Term)` |
| JSX `JsxNode` | `examples/jsx/ast.mbt` | Mutable `Array[JsxNode]`, `Array[JsxAttr]` | `ReadOnlyArray[JsxNode]`, `ReadOnlyArray[JsxAttr]` |
| Markdown `MarkdownIR` | `examples/markdown/markdown_ir.mbt` | Opaque `priv node`, defensive `.copy()` on `children()` / `diagnostics()` | Store and return `ReadOnlyArray` directly (zero read-time copy) |
| Graph DSL `GraphDoc` | `examples/graph-dsl/graph_doc.mbt` | Opaque `priv` fields, defensive `.copy()` on `nodes()` / `tokens()` | Store and return `ReadOnlyArray` directly (zero read-time copy) |

## Decision

Adopt **value-level immutability by construction** with a single collection rule across all cached ASTs and semantic IRs:

1. **Contract on `CstFold[Ast]` and `ReactiveParser::derive_ast`**:
   - Keep the existing zero-overhead signatures:
     - `CstFold[Ast]::fold(self, node : @seam.CstNode) -> Ast`
     - `pub fn[Ast : Eq] ReactiveParser::derive_ast(self, algebra : (@seam.CstNode, (@seam.CstNode) -> Ast) -> Ast) -> @cells.Derived[Ast]` (exclusively owning its internal `CstFold[Ast]` cache)
   - Explicitly specify that `Ast` values cached in `CstFold[Ast]` or published via `ReactiveParser::derive_ast` **must be externally immutable**: no public variant payload, public field, or public accessor may expose a mutable alias (`Array`, `FixedArray`, `Map`, `Ref`, or `mut` field) reachable from the returned value.
   - Because MoonBit has no compiler-checked `Immutable` auto-trait, this is a semantic precondition on `Ast`—alongside `Eq` equivalence and `Hash` consistency—and is enforced statically on every first-party AST type by construction.

2. **Single Collection Rule: `ReadOnlyArray[T]` Everywhere**:
   - All exposed sequence payloads and accessors on cached ASTs and semantic IRs use MoonBit's built-in **`ReadOnlyArray[T]`**—both in open `pub(all) enum` ASTs (`JsonValue`, `Term`, `JsxNode`, `Block`/`Inline`) and in opaque invariant-bearing IRs (`MarkdownIR`, `GraphDoc`).
   - `ReadOnlyArray[T]` has no mutating methods, supports literal/slice/pattern syntax, implements `Eq`, `Hash`, `Compare`, `Show`, `Debug`, `ToJson`, and `Default`, and gives O(1) zero-copy reads without defensive `.copy()` allocations—matching Loom 1.0's own `DiagnosticSet`, `LexResult`, `TokenKinds`, `ReuseMeta`, and `IdentityBaseline`.

3. **Reactive Dependency Graph, Equal-CST Reuse, and Backdating**:
   - **`syntax_view`-backed `derive_ast`**: `ReactiveParser::derive_ast` reads `self.syntax_view` (`@cells.Derived[@seam.SyntaxNode]`) rather than `self.snapshot_input` directly. When an edit or identical `replace_source` produces an equal `SyntaxNode`, `syntax_view` backdates and `derive_ast` skips invoking `fold.fold` altogether.
   - **Equal-CST reuse (`CstFold`)**: Because every cached `Ast` subtree is externally immutable, `CstFold::fold` safely returns cached `Ast` values by reference on `CstNode` cache hits in O(1) with zero copying.
   - **Reactive backdating (`Derived[Ast]`)**: Because callers cannot mutate a previously read `Ast`, `new_ast == old_ast` in `@cells.Derived[Ast]` always compares uncorrupted values and reliably suppresses downstream recomputation on trivia-only or semantically equivalent edits.
   - **Mutable semantic state**: Consumers that intentionally maintain mutable or non-`Eq` state do not use `derive_ast`; they subscribe to `syntax_tree()` or use `watch_semantic` (since renamed `keep_last_good`; see [last-good model API](2026-12-21-last-good-model-api.md)).

## Alternatives Rejected

### Explicit Copy Capability (`Ast : Eq + SnapshotCopy` or `clone` callback)

Requiring `derive_ast` or `CstFold` to clone on every read or cache hit was rejected because it turns O(1) cached reads and subtree hits into O(tree size) allocations, forces immutable ASTs to carry no-op copy boilerplate, and still cannot statically prevent a broken `clone` from leaking a mutable alias.

### Defensive `.copy()` Accessors as a Permanent Target

Returning `Array::copy()` from opaque accessors (`MarkdownIR::children`, `GraphDoc::nodes`) prevents external mutation, but pays an unnecessary allocation on every read. Replacing internal and exposed `Array` fields with `ReadOnlyArray[T]` provides stronger type-level immutability at O(1) read cost.

### Mandatory Opaque Wrapper for All ASTs

Forbidding `pub(all) enum` ASTs in favor of opaque structs + separate `*View` enums adds unnecessary boilerplate for algebraic ASTs (`JsonValue`, `Term`, `JsxNode`, `Block`/`Inline`) when `ReadOnlyArray[T]` already makes their public enum payloads compile-time immutable.

## Follow-Up Implementation Scope

After this ADR is merged, bounded follow-up implementation work covers:

1. **Migrate first-party `pub(all) enum` ASTs to `ReadOnlyArray[T]`**:
   - `examples/json/ast.mbt` (`JsonValue`)
   - `examples/lambda/ast/ast.mbt` (`Term::Module`)
   - `examples/jsx/ast.mbt` (`JsxNode`)
   - `examples/markdown/ast.mbt` (`Block`, `Inline`), coordinated with `#332` (MarkdownIR -> editor projection) and a paired Canopy integration PR.
2. **Eliminate read-time `.copy()` in opaque IRs**:
   - Switch `MarkdownIR` (`children()`, `diagnostics()`) and `GraphDoc` (`nodes()`, `tokens()`, `params()`, `value_tokens()`, `output_tokens()`) to store and return `ReadOnlyArray[T]`.
3. **Regression coverage**:
   - Each migrated language adds a `ReactiveParser::derive_ast` equal-CST reuse and backdating isolation test alongside compile-enforced `ReadOnlyArray` immutability.

## Impact Summary

- **Core Public API & `.mbti` (`loom`, `loom/reactive`)**: `ReactiveParser::derive_ast` takes the fold algebra directly and exclusively owns its internal `CstFold[Ast]` cache, reading `syntax_view` instead of `snapshot_input` to skip redundant `fold` runs on unchanged CSTs.
- **Example Language `.mbti`**: Follow-up migration changes exposed `Array[T]` payloads/accessors to `ReadOnlyArray[T]`, with paired Canopy updates for downstream consumers.
- **Performance**: `derive_ast` reads, `CstFold` cache hits, and `@cells.Derived[Ast]` backdating remain O(1) zero-copy; `syntax_view` backdating additionally skips `fold.fold` on identical CSTs.
