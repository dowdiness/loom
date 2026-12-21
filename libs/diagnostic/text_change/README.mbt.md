# `dowdiness/diagnostic_text_change`

Thin adapter connecting `dowdiness/diagnostic` and `dowdiness/text_change` without requiring `dowdiness/loom`, `dowdiness/seam`, or `dowdiness/incr`.

## API

- `to_change_set(fix, source_id~, source~) -> @text_change.ChangeSet raise FixConversionError`
- `project_range(range, through~, start_bias?, end_bias?) -> @diagnostic.TextRange raise @text_change.ChangeError`
- `project_span(span, source_id~, through~, start_bias?, end_bias?) -> @diagnostic.SourceSpan raise @text_change.ChangeError`
- `remap_labels(diag, source_id~, through~, start_bias?, end_bias?) -> @diagnostic.Diagnostic raise @text_change.ChangeError`

`remap_labels` drops attached `fixes` belonging to the edited `source_id` because fix edits refer to the pre-edit source and would be unsafe to apply after remapping.
