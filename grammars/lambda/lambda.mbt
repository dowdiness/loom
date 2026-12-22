// Public API facade for dowdiness/lambda.

///|
// AST types — Term and Bop remain for evaluation.
pub using @ast {type Term, type Bop, type VarName}

///|
// Typed view types — primary tree navigation API.
pub using @seam {type SyntaxNode, type SyntaxToken, type SyntaxElement}

///|
/// Create a standalone incremental lambda calculus `Parser`.
pub fn new_parser(
  source_id : @diagnostic.SourceId,
  source : String,
) -> @loom.Parser {
  @loom.Parser(source, lambda_language, source_id~)
}

///|
/// Create a reactive incremental lambda calculus `ReactiveParser`.
pub fn new_reactive_parser(
  source_id : @diagnostic.SourceId,
  source : String,
) -> @reactive.ReactiveParser {
  @reactive.ReactiveParser(source, lambda_language, source_id~)
}
