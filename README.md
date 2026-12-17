# Loom

Loom is an incremental, lossless concrete syntax tree (CST) parser framework for MoonBit.

Every token, whitespace run, and recovery leaf stays in the tree, so formatters, diagnostics, and editors work from a single parse. When the source changes, Loom re-lexes and re-parses the affected region and reuses unchanged subtrees from the previous tree.

Any grammar integrates through one `Language[T, K]` value: a lexer (`Lexer[T]`), a recursive-descent parser over `SyntaxContext[T, K]`, and token/syntax-kind traits.

New to the repository? Start with [`core/loom/README.mbt.md`](core/loom/README.mbt.md), read [the architecture overview](docs/architecture/overview.md), and browse [the documentation index](docs/README.md).

## Quick Start

Use MoonBit `1.0.0-rc1+3c0520448` to match CI. Clone with `--recursive` to fetch submodules, then run `moon` inside a module directory:

```bash
git clone --recursive https://github.com/dowdiness/loom.git && cd loom
moon update                               # fetch the package registry index
(cd core/loom && moon test)               # framework module (core/loom/)
(cd grammars/lambda && moon test)         # reference lambda grammar
moon bench --release --target wasm-gc
```

Multi-module workflow: [docs/development/managing-modules.md](docs/development/managing-modules.md).

## Workspace Layout

| Module | Path | Role |
|--------|------|------|
| [`dowdiness/loom`](core/loom/) | `core/loom/` | Incremental parser framework (`loom`, `reactive`, `projection`, `testing`) |
| [`dowdiness/seam`](core/seam/) | `core/seam/` | Language-agnostic CST (`CstNode`, `SyntaxNode`, `TreeBuilder`) |
| [`dowdiness/diagnostic`](libs/diagnostic/core/) | `libs/diagnostic/core/` | Structured diagnostics, source resolution, rendering, fixes |
| [`dowdiness/diagnostic_moji`](libs/diagnostic/moji/) | `libs/diagnostic/moji/` | Grapheme-aware display-cell diagnostic rendering |
| [`dowdiness/diagnostic_pretty`](libs/diagnostic/pretty/) | `libs/diagnostic/pretty/` | Width-aware Unicode diagnostic layouts |
| [`dowdiness/text_change`](libs/text-change/) | `libs/text-change/` | Contiguous text edits (`ChangeSet`, `TextChange`) |
| [`dowdiness/moji`](libs/moji/) | `libs/moji/` | UAX #29 grapheme cluster and word boundaries (UTF-16) |
| [`dowdiness/pretty`](libs/pretty/) | `libs/pretty/` | Wadler-Lindig pretty-printer (`Layout[A]`) |
| [`dowdiness/loom_viz`](libs/viz/) | `libs/viz/` | DOT graph rendering (`DotNode`) |
| [`dowdiness/loomgen`](tools/loomgen/) | `tools/loomgen/` | Code generator for `#loom.*` annotated grammars |
| [`dowdiness/incr`](vendor/incr/) | `vendor/incr/` | Reactive `Input` and `Derived` cells (submodule) |

## Grammars & Examples

| Package | Path | Demonstrates |
|---------|------|--------------|
| [Lambda](grammars/lambda/) | `grammars/lambda/` | Reference grammar: typed `SyntaxNode` views and error recovery |
| [JSON](grammars/json/) | `grammars/json/` | `Lexer::Stateless`, `CstFold`, and pretty-printing |
| [Markdown](grammars/markdown/) | `grammars/markdown/` | `Lexer::Stateful` across line-start, inline, and fenced contexts |
| [MoonBit](grammars/moonbit/) | `grammars/moonbit/` | `Lexer::Batch` with zero-width ASI tokens and coarse CST |
| [CSS](grammars/css/) | `grammars/css/` | Stateless CSS grammar with declaration-list recovery |
| [HTML](grammars/html/) | `grammars/html/` | Stateful HTML grammar with tag and attribute recovery |
| [JSX](grammars/jsx/) | `grammars/jsx/` | Streaming-prefix recovery for truncated inputs |
| [JSON Settings](examples/json-settings/) | `examples/json-settings/` | Reactive semantic validation and last-good projection |
| [Graph DSL](examples/graph-dsl/) | `examples/graph-dsl/` | Source-map token roles and graph lowering |

## Documentation

- [docs/api/loom-api-specification.md](docs/api/loom-api-specification.md) — public API specification
- [docs/README.md](docs/README.md) — full documentation index
- [ROADMAP.md](ROADMAP.md) — active roadmap | [CHANGELOG.md](CHANGELOG.md) — release notes
