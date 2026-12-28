# CodeMirror JSON Example

Reference integration connecting [`grammars/json`](../../grammars/json/) to
[`@dowdiness/loom-codemirror`](../../packages/codemirror/) over a MoonBit JS
`foreign_library` boundary.

## What It Demonstrates

- Exporting a 0-relative JSON CST through `@seam.TreeExportSpec` and `FlatTree`
- Exposing incremental parsing and diagnostics from MoonBit (`json_ffi.mbt`) to
  JavaScript via `#export_name` and `FixedArray`
- Plugging the exported parser into CodeMirror 6 / `@lezer/common` (including
  incremental edits, bracket matching, linting, and `parseMixed` embedding)

## Commands

Run from this directory (`examples/codemirror-json/`), after installing root
npm workspace dependencies (`npm install` at the repository root):

```bash
npm run build:mbt   # build MoonBit JS FFI bundle (js/build_mbt.mjs)
npm test            # run Node/CodeMirror 6 integration tests
npm run bench       # run JS bridge benchmark
```
