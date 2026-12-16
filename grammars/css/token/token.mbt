///|
/// CSS token enum.
#derive(Eq, Debug)
#loom.token
pub(all) enum Token {
  #loom.ident
  Ident // identifiers (property names, values, selectors)
  #loom.punct(":")
  Colon // :
  #loom.punct(";")
  Semicolon // ;
  #loom.punct("{")
  LBrace // {
  #loom.punct("}")
  RBrace // }
  #loom.literal("NumberToken")
  Number // numeric literals
  #loom.trivia
  Whitespace // whitespace (spaces, tabs)
  #loom.error
  Error(String) // lexer error
  #loom.eof
  EOF // end of input
}

///|
pub fn print_token(token : Token) -> String {
  token.to_string()
}

///|
pub fn print_tokens(tokens : Array[Token]) -> String {
  let token_strs = tokens.map(print_token)
  "[" + token_strs.join(", ") + "]"
}

///|
pub extend Token with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Token with Eq::{equal, not_equal}
