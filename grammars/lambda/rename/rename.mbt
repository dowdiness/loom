// Rename + conflict-detection consumer of `CallersPipeline`.
//
// `plan_rename(source_id, pipeline, source, syntax, offset, new_name)` returns a
// `RenamePlan` carrying source edits and `@diagnostic.Diagnostic` conflicts.
// Three conflict classes are detected: sibling-def collision, capture
// (two-pass: forward + converse), and shadow.
//
// Conflict detection is conservative: the analysis layer overcounts to
// guarantee soundness because `Call.resolved_scope` records the binding
// scope, not the call's lexical scope. False positives surface in editor
// UI as "review before applying"; false negatives are correctness bugs.
// See docs/plans/2026-05-19-rename-consumer-design.md.

///|
/// Source-text edit produced by a rename. `(start, end)` is a half-open UTF-16
/// code-unit range into the source; `new_text` is the replacement.
#derive(Eq, Debug)
pub struct TextEdit {
  start : Int32
  end : Int32
  new_text : String
}

///|
pub impl Show for TextEdit with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
/// The result of a rename request: the target def (or None if the
/// offset doesn't land on a binding identifier), the set of source
/// edits, and a diagnostics array carrying conflicts and input errors.
///
/// Editors should apply edits only if `diagnostics` contains no
/// `Error`-severity entries (or surface them and let the user override).
pub struct RenamePlan {
  target : @callers.Def?
  edits : Array[TextEdit]
  diagnostics : Array[@diagnostic.Diagnostic]
}

///|
/// Plan a rename from a source offset: locate the target binding, compute
/// edits, and collect conservative conflict diagnostics.
pub fn plan_rename(
  source_id : @diagnostic.SourceId,
  pipeline : @callers.CallersPipeline,
  _source : String,
  syntax : @seam.SyntaxNode,
  offset : Int32,
  new_name : String,
) -> RenamePlan {
  let (defs, calls, enclosing) = pipeline.facts()
  let target = locate_target(defs, syntax, offset)
  guard target is Some(def) else {
    return {
      target,
      edits: [],
      diagnostics: [make_no_target_diagnostic(offset)],
    }
  }
  guard new_name != def.name else {
    return { target, edits: [], diagnostics: [make_no_op_diagnostic()], }
  }
  let conflicts = [
    check_sibling_collision(source_id, def, new_name, defs, syntax),
    check_forward_capture(
      source_id, def, new_name, defs, calls, enclosing, syntax,
    ),
    check_converse_capture(source_id, def, new_name, calls, enclosing, syntax),
    check_shadow(source_id, def, new_name, defs, enclosing, syntax),
  ]
  {
    target,
    edits: compute_edits(def, defs, calls, enclosing, syntax, new_name),
    diagnostics: [
      for conflict in conflicts if conflict is Some(d) => d
    ],
  }
}

///|
fn compute_edits(
  target : @callers.Def,
  defs : Array[@callers.Def],
  calls : Array[@callers.Call],
  enclosing : Array[(@callers.ScopeId, @callers.ScopeId)],
  syntax : @seam.SyntaxNode,
  new_name : String,
) -> Array[TextEdit] {
  let edit = (start, end) => TextEdit::{ start, end, new_text: new_name, }
  let (name_start, name_end) = name_range_of(target, syntax)
  let edits = [edit(name_start, name_end)]
  for c in calls {
    guard c.callee == target.name else { continue }
    let (start, end) = call_name_range_of(c, syntax)
    if resolve_binding_at(
        start,
        d => d.name == target.name,
        defs,
        enclosing,
        syntax,
      ) ==
      Some(target) {
      edits.push(edit(start, end))
    }
  }
  edits
}

///|
/// The binding that a reference at `offset` sees among the defs `matches`
/// accepts. A rename asks the same question twice: with the current names, and
/// with the target already renamed.
fn resolve_binding_at(
  offset : Int32,
  matches : (@callers.Def) -> Bool,
  defs : Array[@callers.Def],
  enclosing : Array[(@callers.ScopeId, @callers.ScopeId)],
  syntax : @seam.SyntaxNode,
) -> @callers.Def? {
  resolve_binding_from(
    lexical_scope_at(defs, enclosing, offset),
    matches,
    defs,
    enclosing,
    syntax,
    offset,
  )
}

///|
/// Search outwards from `scope`. In each scope the last let completed before
/// `offset` hides the binding the scope itself introduces.
fn resolve_binding_from(
  scope : @callers.ScopeId,
  matches : (@callers.Def) -> Bool,
  defs : Array[@callers.Def],
  enclosing : Array[(@callers.ScopeId, @callers.ScopeId)],
  syntax : @seam.SyntaxNode,
  offset : Int32,
) -> @callers.Def? {
  let visited = @hashset.HashSet([])
  for current = Some(scope) {
    guard current is Some(scope) && !visited.contains(scope) else { break None }
    visited.insert(scope)
    let mut completed_let : @callers.Def? = None
    let mut scope_binding : @callers.Def? = None
    for d in defs {
      guard d.scope == scope && matches(d) else { continue }
      if is_scope_binding_def(d) {
        scope_binding = Some(d)
      } else if d.end <= offset &&
        completed_let.map_or(true, best => d.end >= best.end) &&
        let_container_contains(d, syntax, offset) {
        completed_let = Some(d)
      }
    }
    match (completed_let, scope_binding) {
      (Some(found), _) | (None, Some(found)) => break Some(found)
      (None, None) => continue parent_scope_of(scope, enclosing)
    }
  }
}

///|
fn is_scope_binding_def(def : @callers.Def) -> Bool {
  match def.scope {
    @callers.TopScope => false
    @callers.LambdaScope(start, end) => def.start == start && def.end == end
  }
}

///|
fn let_container_contains(
  def : @callers.Def,
  syntax : @seam.SyntaxNode,
  offset : Int32,
) -> Bool {
  find_def_node(syntax, def).bind(nearest_let_container_range)
  is Some((start, end)) &&
  offset >= start &&
  offset < end
}

///|
fn find_def_node(
  node : @seam.SyntaxNode,
  def : @callers.Def,
) -> @seam.SyntaxNode? {
  if node.end() <= def.start || node.start() >= def.end {
    return None
  }
  if node.start() == def.start &&
    node.end() == def.end &&
    @syntax.SyntaxKind::from_raw(node.kind()) == @syntax.LetDef {
    return Some(node)
  }
  for child in node.children() {
    match find_def_node(child, def) {
      Some(found) => return Some(found)
      None => ()
    }
  }
  None
}

///|
fn nearest_let_container_range(node : @seam.SyntaxNode) -> (Int32, Int32)? {
  for current = node.parent() {
    guard current is Some(parent) else { break None }
    if @syntax.SyntaxKind::from_raw(parent.kind()) is (SourceFile | BlockExpr) {
      break Some((parent.start(), parent.end()))
    }
    continue parent.parent()
  }
}

///|
/// The narrowest known scope around `offset`; the first one seen wins a tie.
fn lexical_scope_at(
  defs : Array[@callers.Def],
  enclosing : Array[(@callers.ScopeId, @callers.ScopeId)],
  offset : Int32,
) -> @callers.ScopeId {
  let mut best = @callers.TopScope
  let consider = (candidate : @callers.ScopeId) => {
    if candidate is LambdaScope(start, end) &&
      offset >= start &&
      offset < end &&
      (match best {
        TopScope => true
        LambdaScope(best_start, best_end) => end - start < best_end - best_start
      }) {
      best = candidate
    }
  }
  for d in defs {
    consider(d.scope)
  }
  for edge in enclosing {
    consider(edge.0)
    consider(edge.1)
  }
  best
}

///|
fn make_no_target_diagnostic(offset : Int32) -> @diagnostic.Diagnostic {
  @diagnostic.Diagnostic::Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("rename"),
    severity=Error,
    message="No binding identifier at offset \{offset}",
    code=@diagnostic.DiagnosticCode::DiagnosticCode(
      "rename.no_target_at_offset",
    ),
  )
}

///|
fn make_no_op_diagnostic() -> @diagnostic.Diagnostic {
  @diagnostic.Diagnostic::Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("rename"),
    severity=Info,
    message="new_name equals existing name; nothing to do",
    code=@diagnostic.DiagnosticCode::DiagnosticCode("rename.no_op"),
  )
}

///|
pub extend TextEdit with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend TextEdit with Eq::{equal, not_equal}

///|
pub extend TextEdit with Show::{output, to_string}
