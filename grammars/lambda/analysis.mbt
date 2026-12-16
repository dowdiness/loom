///|
/// Lambda-owned diagnostic phase for the analysis facade.
#derive(Eq, Debug)
pub(all) enum LambdaDiagnosticPhase {
  ParsePhase
  TypecheckPhase
}

///|
/// A lambda diagnostic produced by parser or type analysis.
#derive(Eq, Debug)
pub(all) enum LambdaDiagnostic {
  ParseDiagnostic(@diagnostic.Diagnostic)
  TypecheckDiagnostic(@typecheck.TypeDiagnostic)
}

///|
/// Build a lambda diagnostic from a parser diagnostic.
pub fn LambdaDiagnostic::from_parse(
  diagnostic : @diagnostic.Diagnostic,
) -> LambdaDiagnostic {
  ParseDiagnostic(diagnostic)
}

///|
/// Build a lambda diagnostic from a type-check diagnostic.
pub fn LambdaDiagnostic::from_typecheck(
  diagnostic : @typecheck.TypeDiagnostic,
) -> LambdaDiagnostic {
  TypecheckDiagnostic(diagnostic)
}

///|
/// Return the analysis phase that produced this diagnostic.
pub fn LambdaDiagnostic::phase(
  self : LambdaDiagnostic,
) -> LambdaDiagnosticPhase {
  match self {
    ParseDiagnostic(_) => ParsePhase
    TypecheckDiagnostic(_) => TypecheckPhase
  }
}

///|
/// Return a display-oriented diagnostic message.
pub fn LambdaDiagnostic::message(self : LambdaDiagnostic) -> String {
  match self {
    ParseDiagnostic(diagnostic) => diagnostic.format()
    TypecheckDiagnostic(diagnostic) => diagnostic.message
  }
}

///|
/// A lambda-owned analysis attachment over a `ReactiveParser`.
pub(all) struct LambdaAnalysis {
  parser : @reactive.ReactiveParser
  typecheck : TypecheckAttachment
  scope : @incr.Scope
  watch : @incr.Watch[Array[LambdaDiagnostic]]
}

///|
/// Create a lambda analysis facade with a fresh reactive parser for `source`.
pub fn LambdaAnalysis::LambdaAnalysis(
  source_id : @diagnostic.SourceId,
  source : String,
) -> LambdaAnalysis {
  attach_lambda_analysis(new_reactive_parser(source_id, source))
}

///|
/// Attach lambda analysis to an existing reactive parser.
pub fn attach_lambda_analysis(
  parser : @reactive.ReactiveParser,
) -> LambdaAnalysis {
  let typecheck = attach_typecheck(parser)
  let scope = @incr.Scope::new(parser.runtime())
  let combined = scope.derived(
    fn() {
      let diagnostics : Array[LambdaDiagnostic] = []
      for diagnostic in parser.diagnostics().get_or_abort().items() {
        diagnostics.push(LambdaDiagnostic::from_parse(diagnostic))
      }
      for diagnostic in typecheck.result.get_or_abort().all_diagnostics {
        diagnostics.push(LambdaDiagnostic::from_typecheck(diagnostic))
      }
      diagnostics
    },
    label="lambda_analysis_diagnostics",
  )
  let watch = scope.add_watch(combined.watch())
  { parser, typecheck, scope, watch, }
}

///|
/// Read the current combined parser + typecheck diagnostics.
pub fn LambdaAnalysis::diagnostics(
  self : LambdaAnalysis,
) -> Array[LambdaDiagnostic] {
  self.watch.read_or_abort().copy()
}

///|
/// Read the current typecheck result.
pub fn LambdaAnalysis::typecheck_result(
  self : LambdaAnalysis,
) -> @typecheck.ModuleTypeResult {
  self.typecheck.get()
}

///|
/// Replace the parser source and publish a coherent analysis update.
pub fn LambdaAnalysis::replace_source(
  self : LambdaAnalysis,
  source : String,
) -> Unit {
  self.parser.replace_source(source)
}

///|
/// Apply an incremental parser change set and publish a coherent analysis update.
pub fn LambdaAnalysis::apply_changes(
  self : LambdaAnalysis,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  self.parser.apply_changes(changes)
}

///|
/// Dispose analysis-owned scopes. Does not dispose the parser.
pub fn LambdaAnalysis::dispose(self : LambdaAnalysis) -> Unit {
  self.scope.dispose()
  self.typecheck.dispose()
}

///|
pub extend LambdaDiagnostic with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend LambdaDiagnostic with Eq::{equal, not_equal}

///|
pub extend LambdaDiagnosticPhase with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend LambdaDiagnosticPhase with Eq::{equal, not_equal}
