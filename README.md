# Loom

Loom is an incremental, lossless concrete syntax tree (CST) parser framework for MoonBit.

Every token, whitespace run, and recovery leaf stays in the tree, so formatters, diagnostics, and editors work from a single parse. When the source changes, Loom re-lexes and re-parses the affected region and reuses unchanged subtrees from the previous tree.

Any grammar integrates through one `Language[T, K]` value: a lexer (`Lexer[T]`), a recursive-descent parser over `SyntaxContext`, and `SyntaxPolicy` / kind traits.

New to the repository? Start with [`core/loom/README.mbt.md`](core/loom/README.mbt.md), read [the architecture overview](docs/architecture/overview.md), and browse [the documentation index](docs/README.md).

## Quick Start

Use MoonBit `1.0.0-rc3+59b6157b9` to match CI. Clone with `--recursive` to fetch submodules, then run `moon` inside a module directory:

```bash
git clone --recursive https://github.com/dowdiness/loom.git
cd loom
moon update                             # fetch the package registry index
(cd core/loom && moon test)             # framework module (core/loom/)
(cd grammars/lambda && moon test)       # reference lambda grammar
moon bench --release --target wasm-gc
```

Multi-module workflow: [docs/development/managing-modules.md](docs/development/managing-modules.md).

## Workspace Layout

| Module | Path | Role |
|--------|------|------|
| [`dowdiness/loom`](core/loom/) | `core/loom/` | Incremental parser framework (`loom`, `projection`, `testing`) |
| [`dowdiness/loom_reactive`](core/reactive/) | `core/reactive/` | Reactive `ReactiveParser`, `Draft`, and `LastGood` pipeline |
| [`dowdiness/seam`](core/seam/) | `core/seam/` | Lossless CST (`CstNode`, `SyntaxNode`, `SyntaxPolicy`, `TreeExportSpec`) |
| [`dowdiness/diagnostic`](libs/diagnostic/core/) | `libs/diagnostic/` | Structured diagnostics, `TextProjection`, fixes (`core`, `moji`, `pretty`, `text_change`) |
| [`dowdiness/moji`](libs/moji/) / [`pretty`](libs/pretty/) / [`loom_viz`](libs/viz/) | `libs/` | Unicode UAX #29 boundaries, Wadler-Lindig pretty-printer, DOT graph viz |
| [`@dowdiness/loom-codemirror`](packages/codemirror/) | `packages/codemirror/` | CodeMirror 6 / `@lezer/common` bridge (`FlatTreeCursor`, `parseMixed`) |
| [`dowdiness/loomgen`](tools/loomgen/) | `tools/loomgen/` | Code generator for `#loom.*` annotated grammars |
| [`dowdiness/incr`](vendor/incr/) | `vendor/incr/` | Reactive `Input` and `Derived` cells (submodule) |

## Grammars & Examples

| Package | Path | Demonstrates |
|---------|------|--------------|
| [Lambda](grammars/lambda/) | `grammars/lambda/` | Reference grammar: typed `SyntaxNode` views and error recovery |
| [JSON](grammars/json/) | `grammars/json/` | `Lexer::stateless`, `CstFold`, `TreeExportSpec`, and pretty-printing |
| [Markdown](grammars/markdown/) | `grammars/markdown/` | `Lexer::stateful` across line-start, inline, and fenced contexts |
| [MoonBit](grammars/moonbit/) | `grammars/moonbit/` | `Lexer::whole_source` with zero-width ASI tokens and coarse CST |
| [CSS](grammars/css/) / [HTML](grammars/html/) / [JSX](grammars/jsx/) | `grammars/` | Declaration-list, tag/attribute, and streaming-prefix error recovery |
| [JSON Settings](examples/json-settings/) | `examples/json-settings/` | Reactive semantic validation and `LastGood` projection |
| [Graph DSL](examples/graph-dsl/) | `examples/graph-dsl/` | Source-map token roles and graph lowering |
| [CodeMirror JSON](examples/codemirror-json/) | `examples/codemirror-json/` | MoonBit JS FFI + live CodeMirror 6 editor integration |

## Documentation

- [docs/api/loom-api-specification.md](docs/reference/loom-api-specification.md) — public API specification
- [docs/README.md](docs/README.md) — full documentation index
- [GitHub Issues](https://github.com/dowdiness/loom/issues?q=is%3Aissue+is%3Aopen+label%3Akind%3Atracker) — active workstreams | [CHANGELOG.md](CHANGELOG.md) — release notes
