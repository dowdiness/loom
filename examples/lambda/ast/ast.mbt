// Ast types for Lambda Calculus

///|
pub type VarName = String

///|
#derive(Eq, FromJson, ToJson, Debug)
pub(all) enum Bop {
  Plus
  Minus
}

///|
pub impl Show for Bop with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
#derive(Eq, ToJson, Debug)
pub(all) enum Term {
  // Integer
  Int(Int32)
  // Variable
  Var(VarName)
  // Lambda abstraction
  Lam(VarName, Term)
  // Application
  App(Term, Term)
  // Binary operation
  Bop(Bop, Term, Term)
  // If-then-else
  If(Term, Term, Term)
  // Let definition — projection/display wrapper for a module binding row
  LetDef(VarName, Term)
  // Module — flattened definitions with a body expression
  Module(ReadOnlyArray[(VarName, Term)], Term)
  // Unit — terminal for definition-only source files
  Unit
  // Unbound variable — semantic error from name resolution
  Unbound(VarName)
  // Error term for malformed/missing nodes
  Error(String)
  // Hole — placeholder for deleted or incomplete nodes
  Hole(Int32)
}

///|
pub impl Show for Term with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub fn print_term(term : Term) -> String {
  term_to_source(term)
}

///|
test "print_term - unbound variant" {
  inspect(print_term(Term::Unbound("x")), content="<unbound: x>")
}

///|
test "print_term - error variant" {
  inspect(
    print_term(Term::Error("missing body")),
    content="<error: missing body>",
  )
  inspect(print_term(Term::Error("")), content="<error: >")
}

///|
pub extend Bop with Eq::{not_equal, equal}

///|
pub extend Bop with @moonbitlang/core/json.FromJson::{from_json}

///|
pub extend Bop with ToJson::{to_json}

///|
pub extend Bop with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Bop with Show::{to_string, output}

///|
pub extend Term with Eq::{not_equal, equal}

///|
pub extend Term with ToJson::{to_json}

///|
pub extend Term with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Term with Show::{to_string, output}
