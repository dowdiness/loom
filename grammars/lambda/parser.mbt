// Parser for Lambda Calculus expressions

///|
pub suberror ParseError {
  ParseError(String)
}

///|
pub impl Show for ParseError with fn output(self, logger) {
  match self {
    ParseError(msg) => logger.write_string("ParseError(" + msg + ")")
  }
}

///|
pub extend ParseError with Show::{output, to_string}

///|
/// Parse the input string into a Term (without position information).
pub fn parse(
  source_id : @diagnostic.SourceId,
  input : String,
) -> @ast.Term raise ParseError {
  let (term, diags) = parse_term(source_id, input)
  if diags.length() > 0 {
    let diagnostic = diags.items()[0]
    raise ParseError(diagnostic.format())
  }
  term
}

///|
/// Parse a source string (LetDef* Expression?) and convert to Term.
pub fn parse_term(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@ast.Term, @loom.DiagnosticSet) {
  let snap = @loom.Parser(source, lambda_language, source_id~).snapshot()
  (syntax_node_to_term(snap.syntax), snap.diagnostics)
}
