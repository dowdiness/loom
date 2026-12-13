///|
test "MarkdownIR recovery ignores foreign primary and local secondary labels" {
  let source_a = @diagnostic.SourceId("markdown-source-a")
  let source_b = @diagnostic.SourceId("markdown-source-b")
  let source = "unexpected"
  let overlap = try! @diagnostic.TextRange::from_offsets(0, 1)
  let incoming = @diagnostic.Diagnostic::Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("lexer"),
    severity=@diagnostic.DiagnosticSeverity::all()[0],
    code=Some(@diagnostic.DiagnosticCode("markdown-test.foreign-primary")),
    message="foreign primary must not select",
    labels=[
      @diagnostic.DiagnosticLabel::DiagnosticLabel(
        @diagnostic.LabelStyle::Primary,
        @diagnostic.SourceSpan::SourceSpan(source_b, overlap),
        Some("foreign primary"),
      ),
      @diagnostic.DiagnosticLabel::DiagnosticLabel(
        @diagnostic.LabelStyle::Secondary,
        @diagnostic.SourceSpan::SourceSpan(source_a, overlap),
        Some("local secondary"),
      ),
    ],
  )
  let ir = genuine_recovery_source_ir(
    source_a,
    source,
    diagnostics=@loom.DiagnosticSet([incoming]),
  )
  match ir.children() {
    [recovered] => {
      let attached = recovered.diagnostics()
      inspect(attached.length(), content="1")
      inspect(attached[0].message(), content="recovered malformed Markdown")
      inspect(attached[0].origin().name(), content="parser")
      match attached[0].labels() {
        [label] => {
          inspect(
            label.style() is @diagnostic.LabelStyle::Primary,
            content="true",
          )
          inspect(label.span().source_id() == source_a, content="true")
        }
        _ => fail("expected one fallback primary label")
      }
    }
    _ => fail("expected one recovered MarkdownIR child")
  }
}

///|
test "MarkdownIR recovery preserves ordered styled labels from the current source" {
  let source_a = @diagnostic.SourceId("markdown-multi-label-a")
  let source_b = @diagnostic.SourceId("markdown-multi-label-b")
  let source = "unexpected"
  let overlap = try! @diagnostic.TextRange::from_offsets(0, 1)
  let labels = [
    @diagnostic.DiagnosticLabel::DiagnosticLabel(
      @diagnostic.LabelStyle::Secondary,
      @diagnostic.SourceSpan::SourceSpan(source_b, overlap),
      Some("foreign secondary"),
    ),
    @diagnostic.DiagnosticLabel::DiagnosticLabel(
      @diagnostic.LabelStyle::Primary,
      @diagnostic.SourceSpan::SourceSpan(source_b, overlap),
      Some("foreign primary"),
    ),
    @diagnostic.DiagnosticLabel::DiagnosticLabel(
      @diagnostic.LabelStyle::Secondary,
      @diagnostic.SourceSpan::SourceSpan(source_a, overlap),
      Some("local secondary"),
    ),
    @diagnostic.DiagnosticLabel::DiagnosticLabel(
      @diagnostic.LabelStyle::Primary,
      @diagnostic.SourceSpan::SourceSpan(source_a, overlap),
      Some("local primary"),
    ),
  ]
  let incoming = @diagnostic.Diagnostic::Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("lexer"),
    severity=@diagnostic.DiagnosticSeverity::all()[0],
    message="preserve all labels",
    labels~,
  )
  let ir = genuine_recovery_source_ir(
    source_a,
    source,
    diagnostics=@loom.DiagnosticSet([incoming]),
  )
  match ir.children() {
    [recovered] => {
      let attached : ReadOnlyArray[@diagnostic.Diagnostic] = recovered.diagnostics()
      inspect(attached == [incoming], content="true")
      let copied_labels = attached[0].labels()
      copied_labels.push(copied_labels[0])
      inspect(attached[0].labels().length(), content="4")
      inspect(recovered.diagnostics().length(), content="1")
    }
    _ => fail("expected one recovered MarkdownIR child")
  }
}

///|
test "MarkdownIR recovery uses positive half-open overlap in the current source" {
  let source_a = @diagnostic.SourceId("markdown-half-open-a")
  let source_b = @diagnostic.SourceId("markdown-half-open-b")
  let source = "unexpected"
  let diagnostics = @loom.DiagnosticSet([
    test_lexer_diagnostic_at(
      source_a, "zero-width start", 0, 0, "markdown-test.zero",
    ),
    test_lexer_diagnostic_at(
      source_a, "positive local overlap", 0, 1, "markdown-test.positive",
    ),
    test_lexer_diagnostic_at(
      source_a,
      "zero-width end",
      source.length(),
      source.length(),
      "markdown-test.zero",
    ),
    test_lexer_diagnostic_at(
      source_b, "foreign numeric overlap", 0, 1, "markdown-test.foreign",
    ),
  ])
  let ir = genuine_recovery_source_ir(source_a, source, diagnostics~)
  match ir.children() {
    [recovered] =>
      inspect(
        recovered
        .diagnostics()
        .map(diagnostic => diagnostic.message())
        .join("|"),
        content="positive local overlap",
      )
    _ => fail("expected one recovered MarkdownIR child")
  }
}
