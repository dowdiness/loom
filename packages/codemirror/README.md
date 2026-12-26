# `@dowdiness/loom-codemirror`

Reusable, language-agnostic bridge connecting [Loom](https://github.com/dowdiness/loom) incremental CSTs (`TreeExportSpec` + `FlatTree`) to `@lezer/common` and CodeMirror 6.

## Architecture

- **`@dowdiness/loom-codemirror/lezer`** (`src/lezer.ts`, depends only on `@lezer/common`):
  - `validateSpec(specJson)` — strictly validates `TreeExportSpec::to_json()` (`1..=65535` contiguous IDs, unique names, valid `topId`, valid `openedBy`/`closedBy` targets).
  - `buildNodeSet(specJson, { props })` — reserves ID `0` for `NodeType.none` and attaches `NodeProp.openedBy` / `NodeProp.closedBy` as `[NodeProp, value]` tuples.
  - `FlatTreeCursor` — zero-copy `BufferCursor` supporting both JS `number[]` and `Int32Array`.
  - `buildTreeFromFlatSlice(slice, nodeSet)` / `LoomLezerParser` — synchronous `Tree.build` with zero silent `Tree.empty` fallbacks.
- **`@dowdiness/loom-codemirror`** (`src/codemirror.ts`, `src/lint.ts`):
  - `createLoomLanguage(config)` — owns an isolated `LoomSession` per `EditorState` inside a `Prec.high` `StateField`, detects linear edits vs. `EditorState` branches in O(1) via `Text` reference identity, and serves the immutable `Tree` to CM6's `Language` via `ParseContext.get()` (zero mutable closure cache, zero double-parse on `EditorState.create()`).
  - `createLoomLinter(handle, options)` — reads diagnostics directly from the `StateField` snapshot, converts `DiagnosticFix` entries into CM6 lint `Action`s, and refuses to silently fabricate `(0, 0)` spans for label-less diagnostics (`onUnlocated: "throw" | "skip" | ((diagnostic) => void)`).

## Editor-Friendly Recovery Patterns

CodeMirror 6 autocompletion queries `syntaxTree(state).resolveInner(pos, -1)` while the user is mid-expression (unclosed strings, unclosed brackets/parens, missing argument or property value). To keep enclosing nodes intact during typing:

1. **Always close started container nodes on EOF**: in your Loom parser, wrap containers (`ObjectNode`, `ArrayNode`, `MemberNode`, `Call`, `Args`) with `ctx.node(...)` and report an error via `ctx.expect(...)` or `ctx.error_expected(...)` on missing closing delimiters instead of aborting or wrapping the entire parent in `ErrorNode`.
2. **Emit partial tokens up to EOF**: unclosed strings or incomplete tokens should still terminate cleanly inside the enclosing container so `resolveInner(pos, -1)` walks up to `MemberNode` / `ObjectNode` / `Args`.
3. **Skip trailing trivia before `resolveInner`**: when a grammar attaches trailing whitespace before EOF to the root node (e.g. `{"a": [1, `), walk back past trailing whitespace before calling `syntaxTree(state).resolveInner(pos, -1)` so the probe lands inside the unclosed container (`ArrayNode` / `MemberNode`).
4. **Register bracket pairs in `TreeExportSpec`**: passing `brackets=[(LBraceToken, RBraceToken), ...]` automatically populates `openedBy` / `closedBy` for CodeMirror's `bracketMatching()`.

See `examples/codemirror-json/` for a complete MoonBit `--target js` foreign-library FFI, JSON `styleTags` + `foldInside` wiring, and end-to-end CodeMirror 6 tests.
