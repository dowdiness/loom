// Type definitions for the bidirectional type checker.

///|
#derive(Eq, Debug)
pub(all) enum Type {
  TInt
  TArrow(Type, Type)
  TUnit
  TError
}

///|
pub impl Show for Type with fn output(self, logger) {
  match self {
    TInt => logger.write_string("Int")
    TUnit => logger.write_string("Unit")
    TError => logger.write_string("<error>")
    TArrow(param, ret) => {
      // Parenthesize left-side arrows for readability: (A -> B) -> C
      match param {
        TArrow(_, _) => {
          logger.write_string("(")
          param.output(logger)
          logger.write_string(")")
        }
        _ => param.output(logger)
      }
      logger.write_string(" -> ")
      ret.output(logger)
    }
  }
}

///|
#derive(Eq, Debug)
pub(all) struct TypeDiagnostic {
  message : String
  def_name : String?
  range : @diagnostic.TextRange?
}

///|
pub impl Show for TypeDiagnostic with fn output(self, logger) {
  logger.write_string(self.message)
  match self.def_name {
    Some(name) => {
      logger.write_string(" (in ")
      logger.write_string(name)
      logger.write_string(")")
    }
    None => ()
  }
}

///|
#derive(Eq, Debug)
pub(all) struct TypeResult {
  typ : Type
  had_error : Bool
}

///|
#derive(Eq, Debug)
pub(all) enum TypeEnv {
  Empty
  Bind(TypeEnv, String, Type)
}

///|
pub fn TypeEnv::lookup(self : TypeEnv, name : String) -> Type? {
  match self {
    Empty => None
    Bind(parent, n, t) => if n == name { Some(t) } else { parent.lookup(name) }
  }
}

///|
pub fn TypeEnv::bind(self : TypeEnv, name : String, typ : Type) -> TypeEnv {
  Bind(self, name, typ)
}

///|
#derive(Eq, Debug)
pub(all) enum TypedTerm {
  Int(Int32)
  Unit
  Var(String)
  Lam(String, Type?, TypedTerm)
  App(TypedTerm, TypedTerm)
  Bop(@ast.Bop, TypedTerm, TypedTerm)
  If(TypedTerm, TypedTerm, TypedTerm)
  Module(ReadOnlyArray[(String, TypedTerm)], TypedTerm)
  Unbound(String)
  Error(String)
  Hole(Int32)
}

///|
pub impl Show for TypedTerm with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
/// Identity key for a top-level definition within a module. Hashed on
/// `name` only: position-independent, so inserting a new def at position 0
/// does not invalidate existing `DefId`s minted for subsequent defs.
/// Position lookup is done through `PipelineState::name_to_idx` maintained
/// by `rebuild_chain`. Invariant: one def per name in a module.
#derive(Eq, Hash, Debug)
pub(all) struct DefEntry {
  name : String
}

///|
#derive(Eq, Debug)
pub(all) struct ResolvedModule {
  defs : Array[(String, TypedTerm)]
  body : TypedTerm
}

///|
#derive(Eq, Debug)
pub(all) struct ModuleTypeResult {
  body_type : TypeResult
  def_types : Array[(String, TypeResult)]
  all_diagnostics : Array[TypeDiagnostic]
}

///|
/// Return value from `build_typecheck_pipeline_with_index`.
///
/// Bundles the pipeline Derived with an InternTable and DerivedMap for
/// query-by-DefId access to cached type results.
pub(all) struct TypecheckIndex {
  intern_table : @incr.InternTable[DefEntry]
  derived_map : @incr.DerivedMap[@incr.InternId, TypeResult]
}

///|
pub extend DefEntry with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend DefEntry with Eq::{equal, not_equal}

///|
pub extend DefEntry with Hash::{hash, hash_combine}

///|
pub extend ModuleTypeResult with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ModuleTypeResult with Eq::{equal, not_equal}

///|
pub extend ResolvedModule with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ResolvedModule with Eq::{equal, not_equal}

///|
pub extend Type with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Type with Eq::{equal, not_equal}

///|
pub extend Type with Show::{output, to_string}

///|
pub extend TypeDiagnostic with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend TypeDiagnostic with Eq::{equal, not_equal}

///|
pub extend TypeDiagnostic with Show::{output, to_string}

///|
pub extend TypeEnv with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend TypeEnv with Eq::{equal, not_equal}

///|
pub extend TypeResult with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend TypeResult with Eq::{equal, not_equal}

///|
pub extend TypedTerm with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend TypedTerm with Eq::{equal, not_equal}

///|
pub extend TypedTerm with Show::{output, to_string}
