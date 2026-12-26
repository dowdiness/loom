///|
test "DiagnosticSet::to_flat_json serializes empty, coded, uncoded, and fallback spans" {
  let empty = @loom.DiagnosticSet::empty()
  assert_eq(empty.to_flat_json_string(), "[]")

  let source_id = @diagnostic.SourceId("diag.json")
  let d_err = @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("parser"),
    severity=Error,
    message="unexpected token",
    code=@diagnostic.DiagnosticCode("E001"),
    labels=[
      @diagnostic.DiagnosticLabel(
        Secondary,
        @diagnostic.SourceSpan(source_id, range_of(0, 1)),
        message="context",
      ),
      @diagnostic.DiagnosticLabel(
        Primary,
        @diagnostic.SourceSpan(source_id, range_of(2, 5)),
        message="here",
      ),
    ],
  )
  let d_warn = @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("linter"),
    severity=Warning,
    message="trailing comma",
    labels=[
      @diagnostic.DiagnosticLabel(
        Secondary,
        @diagnostic.SourceSpan(source_id, range_of(6, 7)),
      ),
    ],
  )
  let d_info = @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("info"),
    severity=Info,
    message="note without labels",
  )
  let d_hint = @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("hint"),
    severity=Hint,
    message="consider simplifying",
  )
  let set = @loom.DiagnosticSet([d_err, d_warn, d_info, d_hint][:])
  let expected : Json = [
    {
      "from": 2,
      "to": 5,
      "severity": "error",
      "message": "unexpected token",
      "code": "E001",
    },
    { "from": 6, "to": 7, "severity": "warning", "message": "trailing comma" },
    { "from": 0, "to": 0, "severity": "info", "message": "note without labels" },
    {
      "from": 0,
      "to": 0,
      "severity": "hint",
      "message": "consider simplifying",
    },
  ]
  assert_eq(set.to_flat_json(), expected)
  assert_eq(set.to_flat_json_string(), expected.stringify())
}
