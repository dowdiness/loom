# Loom

A generic incremental lossless CST parser framework for MoonBit — edit-aware lexing,
lossless green trees (CST), O(1) subtree reuse, error recovery, and reactive cells.
Any grammar plugs in via a single `Language[T, K]` value.

**New here?** Start with the [Loom 1.0 API specification](docs/api/loom-api-specification.md), then browse the [docs index](docs/README.md).

## Quick Start

Use MoonBit compiler/core `1.0.0-rc1+3c0520448` to match CI. Run `moon` from the relevant module directory, and clone with `--recursive` for the git submodules:

```bash
git clone --recursive https://github.com/dowdiness/loom.git && cd loom
moon update                               # fetch the package registry index
(cd core/loom && moon test)               # framework module (core/loom/)
(cd grammars/lambda && moon test)         # reference lambda grammar
moon bench --release --target wasm-gc
```

Multi-module development workflow: [docs/development/managing-modules.md](docs/development/managing-modules.md).

## Workspace Layout

| Module | Path | Purpose |
|--------|------|---------|
| [`dowdiness/loom`](core/loom/) | `core/loom/` | Parser framework (`loom`, `loom/projection`, `loom/reactive`, `loom/testing`) |
| [`dowdiness/seam`](core/seam/) | `core/seam/` | Language-agnostic CST infrastructure (`CstNode` / `SyntaxNode`) |
| [`dowdiness/diagnostic`](libs/diagnostic/core/) | `libs/diagnostic/core/` | Parser-independent structured diagnostics, rendering, and atomic fixes |
| [`dowdiness/diagnostic_moji`](libs/diagnostic/moji/) | `libs/diagnostic/moji/` | Opt-in Unicode display-cell rendering adapter for structured diagnostics |
| [`dowdiness/diagnostic_pretty`](libs/diagnostic/pretty/) | `libs/diagnostic/pretty/` | Opt-in width-aware Unicode report layouts with semantic annotations |
| [`dowdiness/text_change`](libs/text-change/) | `libs/text-change/` | Pure contiguous text-change utilities (`ChangeSet`, `TextChange`) |
| [`dowdiness/moji`](libs/moji/) | `libs/moji/` | UAX #29 grapheme cluster + word boundary segmentation, UTF-16 indexed |
| [`dowdiness/pretty`](libs/pretty/) | `libs/pretty/` | Wadler-Lindig pretty-printer (generic `Layout[A]`, annotations) |
| [`dowdiness/loom_viz`](libs/viz/) | `libs/viz/` | DOT graph renderer (`DotNode` trait) |
| [`dowdiness/loomgen`](tools/loomgen/) | `tools/loomgen/` | Code generator for `#loom.*` annotated grammars |
| [`dowdiness/incr`](vendor/incr/) | `vendor/incr/` | Salsa-inspired reactive inputs / derived cells (submodule) |

## Grammars & Examples

| Grammar / Example | Path | Purpose |
|-------------------|------|---------|
| [Lambda Calculus](grammars/lambda/) | `grammars/lambda/` | Reference grammar — typed `SyntaxNode` views, error recovery, CRDT exploration |
| [JSON](grammars/json/) | `grammars/json/` | Stateless `Lexer::Stateless` + `CstFold` + pretty-printer |
| [Markdown](grammars/markdown/) | `grammars/markdown/` | Stateful `Lexer::Stateful` — line-start / inline / fenced code contexts |
| [MoonBit](grammars/moonbit/) | `grammars/moonbit/` | Batch lexer (`Lexer::Batch`, zero-length ASI tokens) + coarse Loom CST grammar |
| [CSS](grammars/css/) | `grammars/css/` | Stateless CSS parser with error recovery |
| [HTML](grammars/html/) | `grammars/html/` | Stateful HTML parser with tag/attribute recovery |
| [JSX](grammars/jsx/) | `grammars/jsx/` | Streaming-prefix error recovery — every EOF truncation keeps already-parsed content |
| [JSON Settings](examples/json-settings/) | `examples/json-settings/` | Application example: reactive semantic validation & settings projection |
| [Graph DSL](examples/graph-dsl/) | `examples/graph-dsl/` | Application example: source-map/token-role graph authoring & lowering |

## Documentation

- [docs/api/loom-api-specification.md](docs/api/loom-api-specification.md) — Loom 1.0 public API specification
- [docs/README.md](docs/README.md) — navigation index (start here, architecture, API, archive)
- [ROADMAP.md](ROADMAP.md) — phase status and future work
- [CHANGELOG.md](CHANGELOG.md) — user-facing changes
