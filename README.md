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
cd loom && moon test                    # framework module (loom/)
cd examples/lambda && moon test         # lambda example
cd examples/lambda && moon bench --release --target wasm-gc
```

Multi-module development workflow: [docs/development/managing-modules.md](docs/development/managing-modules.md).

## Modules

Core framework:

| Module | Path | Purpose |
|--------|------|---------|
| [`dowdiness/diagnostic`](diagnostic/) | `diagnostic/` | Parser-independent structured diagnostics, rendering, and atomic fixes |
| [`dowdiness/diagnostic_moji`](diagnostic-moji/) | `diagnostic-moji/` | Opt-in Unicode display-cell rendering adapter for structured diagnostics |
| [`dowdiness/diagnostic_pretty`](diagnostic-pretty/) | `diagnostic-pretty/` | Opt-in width-aware Unicode report layouts with semantic annotations |
| [`dowdiness/loom`](loom/) | `loom/` | Parser framework (`loom`, `loom/projection`, `loom/reactive`, `loom/testing`) |
| [`dowdiness/loom_viz`](viz/) | `viz/` | DOT graph renderer (`DotNode` trait) |
| [`dowdiness/seam`](seam/) | `seam/` | Language-agnostic CST infrastructure (`CstNode` / `SyntaxNode`) |
| [`dowdiness/incr`](incr/) | `incr/` | Salsa-inspired reactive inputs / derived cells |
| [`dowdiness/text_change`](text-change/) | `text-change/` | Pure contiguous text-change utilities (`ChangeSet`, `TextChange`) |
| [`dowdiness/moji`](moji/) | `moji/` | UAX #29 grapheme cluster + word boundary segmentation, UTF-16 indexed |
| [`dowdiness/pretty`](pretty/) | `pretty/` | Wadler-Lindig pretty-printer (generic `Layout[A]`, annotations) |

## Examples

| Example | Path | Purpose |
|---------|------|---------|
| [Lambda Calculus](examples/lambda/) | `examples/lambda/` | Reference grammar — typed `SyntaxNode` views, error recovery, CRDT exploration |
| [JSON](examples/json/) | `examples/json/` | Stateless `Lexer::Stateless` + `CstFold` + pretty-printer |
| [JSON Settings](examples/json-settings/) | `examples/json-settings/` | Reactive semantic validation & settings projection |
| [Markdown](examples/markdown/) | `examples/markdown/` | Stateful `Lexer::Stateful` — line-start / inline / fenced code contexts |
| [CSS](examples/css/) | `examples/css/` | Stateless CSS parser with error recovery |
| [HTML](examples/html/) | `examples/html/` | Stateful HTML parser with tag/attribute recovery |
| [JSX](examples/jsx/) | `examples/jsx/` | Streaming-prefix error recovery — every EOF truncation keeps already-parsed content |
| [MoonBit](examples/moonbit/) | `examples/moonbit/` | Batch lexer (`Lexer::Batch`, zero-length ASI tokens) + coarse Loom CST grammar |
| [Graph DSL](examples/graph-dsl/) | `examples/graph-dsl/` | Source-map/token-role graph authoring example with graph-operation lowering |

## Documentation

- [docs/api/loom-api-specification.md](docs/api/loom-api-specification.md) — Loom 1.0 public API specification
- [docs/README.md](docs/README.md) — navigation index (start here, architecture, API, archive)
- [ROADMAP.md](ROADMAP.md) — phase status and future work
- [CHANGELOG.md](CHANGELOG.md) — user-facing changes
