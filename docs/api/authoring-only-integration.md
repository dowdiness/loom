# Authoring-Only Loom Integration

Use this pattern when you want Loom for editor diagnostics, outlines, or CST projections without adding `dowdiness/loom` or `dowdiness/seam` to your runtime or browser bundle.

If your runtime is fine depending on Loom directly, skip this boundary and use `@loom.Parser` or `@reactive.ReactiveParser` directly.

## The Boundary

Split responsibilities across two packages:

- **Runtime package**: owns your shipped parser/evaluator. No imports from `dowdiness/loom` or `dowdiness/seam`.
- **Authoring package**: depends on `dowdiness/loom` and `dowdiness/seam`, runs editor analysis, and returns language-owned types behind a small facade.

```mbt nocheck
// authoring package
pub struct AuthoringSnapshot {
  diagnostics : Array[AuthoringDiagnostic]
  outline : Array[OutlineItem]
}

pub fn analyze_for_editor(
  source_id : @diagnostic.SourceId,
  source : String,
) -> AuthoringSnapshot {
  let parser = @reactive.ReactiveParser(source, my_language, source_id~)
  let snap = parser.current_snapshot()
  {
    diagnostics: lower_diagnostics(snap.diagnostics),
    outline: project_outline(snap.syntax),
  }
}
```

Editor callers see only `AuthoringSnapshot`. Runtime callers keep using the independent runtime package unchanged.

## Design Rules

- **Keep `SourceId` stable**: allocate `@diagnostic.SourceId` at the document boundary and reuse it across edits to that file. Never derive it from source text or diagnostic messages.
- **Separate live diagnostics from last-good models**: for stateful editor sessions, pair `@reactive.ReactiveParser` with `watch_semantic` so syntax errors show immediately without clearing the last valid model. See [Last-Good Semantic Models](last-good-semantic-attachment.md).
- **Use versioned dependencies for published packages**: local path dependencies work for spikes, not for published runtime modules.

## Quick Verification Checklist

1. Runtime `moon.mod` / `moon.mod.json` files do not depend on `dowdiness/loom` or `dowdiness/seam`.
2. Runtime or browser-reachable `moon.pkg` files do not import the authoring package, `@loom`, or `@seam`.
3. Public editor APIs return language-owned types rather than exposing `@loom.Parser` or `@seam.SyntaxNode` directly.
4. Downstream browser or `wasm-gc` builds succeed if Loom enters any bundle target.

Quick check before merging:

```bash
rg 'dowdiness/(loom|seam)|@loom|@seam' --glob 'moon.mod*' --glob 'moon.pkg' --glob '*.mbt'
```
