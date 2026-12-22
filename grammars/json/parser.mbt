// Public API for JSON parsing.

///|
pub suberror ParseError {
  ParseError(String)
}

///|
/// Parse a JSON string, raising on any error.
pub fn parse(
  source_id : @diagnostic.SourceId,
  input : String,
) -> JsonValue raise ParseError {
  let (value, diags) = parse_json(source_id, input)
  if diags.length() > 0 {
    let diagnostic = diags.items()[0]
    raise ParseError(diagnostic.format())
  }
  match value {
    Error(msg) => raise ParseError(msg)
    _ => value
  }
}

///|
/// Parse a JSON string, returning the value and any diagnostics.
pub fn parse_json(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (JsonValue, @loom.DiagnosticSet) {
  let snap = json_language.parse_once(source, source_id~)
  (syntax_node_to_json(snap.syntax), snap.diagnostics)
}
