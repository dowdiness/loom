///|
pub fn check_sibling_collision(
  source_id : @diagnostic.SourceId,
  target : @callers.Def,
  new_name : String,
  defs : Array[@callers.Def],
  syntax : @seam.SyntaxNode,
) -> @diagnostic.Diagnostic? {
  defs
  .iter()
  .find_first(d => {
    d != target && d.name == new_name && defs_are_siblings(target, d, syntax)
  })
  .map(collider => {
    rename_conflict(
      source_id,
      "rename.sibling_collision",
      "Cannot rename to '\{new_name}': another binding with that name already exists in the same scope",
      at=name_range_of(target, syntax),
      related=name_range_of(collider, syntax),
      "existing binding",
    )
  })
}

///|
fn defs_are_siblings(
  target : @callers.Def,
  other : @callers.Def,
  syntax : @seam.SyntaxNode,
) -> Bool {
  if target.scope != other.scope {
    return false
  }
  let target_is_scope_binding = is_scope_binding_def(target)
  let other_is_scope_binding = is_scope_binding_def(other)
  if target_is_scope_binding || other_is_scope_binding {
    return target_is_scope_binding && other_is_scope_binding
  }
  same_let_container(target, other, syntax)
}

///|
fn same_let_container(
  a : @callers.Def,
  b : @callers.Def,
  syntax : @seam.SyntaxNode,
) -> Bool {
  match (find_def_node(syntax, a), find_def_node(syntax, b)) {
    (Some(a_node), Some(b_node)) =>
      nearest_let_container_range(a_node) == nearest_let_container_range(b_node)
    _ => false
  }
}

///|
/// True iff `ancestor` is a strict lexical ancestor of `descendant`.
pub fn is_strict_ancestor(
  ancestor : @callers.ScopeId,
  descendant : @callers.ScopeId,
  enclosing : Array[(@callers.ScopeId, @callers.ScopeId)],
) -> Bool {
  ancestor != descendant &&
  (for scope = descendant {
    guard parent_scope_of(scope, enclosing) is Some(parent) else { break false }
    if parent == ancestor {
      break true
    }
    continue parent
  })
}

///|
/// Forward-capture check: references edited from target.name to
/// `new_name` must still resolve to the renamed target.
pub fn check_forward_capture(
  source_id : @diagnostic.SourceId,
  target : @callers.Def,
  new_name : String,
  defs : Array[@callers.Def],
  calls : Array[@callers.Call],
  enclosing : Array[(@callers.ScopeId, @callers.ScopeId)],
  syntax : @seam.SyntaxNode,
) -> @diagnostic.Diagnostic? {
  for c in calls {
    guard c.callee == target.name else { continue }
    let (call_start, _) = call_name_range_of(c, syntax)
    let binding_of = matches => {
      resolve_binding_at(call_start, matches, defs, enclosing, syntax)
    }
    guard binding_of(d => d.name == target.name) == Some(target) &&
      binding_of(d => d == target || d.name == new_name) is Some(capturer) &&
      capturer != target else {
      continue
    }
    return Some(
      rename_conflict(
        source_id,
        "rename.capture",
        "Cannot rename to '\{new_name}': an existing binding with that name would capture references",
        at=name_range_of(target, syntax),
        related=name_range_of(capturer, syntax),
        "capturing binding",
      ),
    )
  }
  None
}

///|
/// Converse-capture check: if an existing call to `new_name` resolves at
/// an ancestor-or-equal scope, the renamed target may intercept it.
pub fn check_converse_capture(
  source_id : @diagnostic.SourceId,
  target : @callers.Def,
  new_name : String,
  calls : Array[@callers.Call],
  enclosing : Array[(@callers.ScopeId, @callers.ScopeId)],
  syntax : @seam.SyntaxNode,
) -> @diagnostic.Diagnostic? {
  for c in calls {
    guard c.callee == new_name else { continue }
    let call_range = call_name_range_of(c, syntax)
    guard (
        c.resolved_scope == target.scope ||
        is_strict_ancestor(c.resolved_scope, target.scope, enclosing)
      ) &&
      target_visible_at_source_position(target, syntax, call_range.0) else {
      continue
    }
    return Some(
      rename_conflict(
        source_id,
        "rename.capture",
        "Cannot rename to '\{new_name}': an existing reference to that name may be captured",
        at=call_range,
        related=name_range_of(target, syntax),
        "renamed binding would intercept",
        notes=[
          "Conservative check: false positives may occur if the call's lexical chain does not pass through the renamed scope.",
        ],
      ),
    )
  }
  None
}

///|
fn target_visible_at_source_position(
  target : @callers.Def,
  syntax : @seam.SyntaxNode,
  offset : Int32,
) -> Bool {
  if is_scope_binding_def(target) {
    offset >= target.start && offset < target.end
  } else {
    target.end <= offset && let_container_contains(target, syntax, offset)
  }
}

///|
/// Shadow check: renaming to an outer visible binding name is legal but
/// changes readability and should be surfaced as a warning.
pub fn check_shadow(
  source_id : @diagnostic.SourceId,
  target : @callers.Def,
  new_name : String,
  defs : Array[@callers.Def],
  enclosing : Array[(@callers.ScopeId, @callers.ScopeId)],
  syntax : @seam.SyntaxNode,
) -> @diagnostic.Diagnostic? {
  let target_range = name_range_of(target, syntax)
  guard shadow_lookup_scope(target, enclosing) is Some(scope) &&
    resolve_binding_from(
      scope,
      d => d.name == new_name,
      defs,
      enclosing,
      syntax,
      target_range.0,
    )
    is Some(outer) &&
    outer != target &&
    !defs_are_siblings(target, outer, syntax) else {
    return None
  }
  Some(
    rename_conflict(
      source_id,
      "rename.shadow",
      "Renaming to '\{new_name}' shadows an outer binding",
      severity=Warning,
      at=target_range,
      related=name_range_of(outer, syntax),
      "shadowed binding",
    ),
  )
}

///|
fn shadow_lookup_scope(
  target : @callers.Def,
  enclosing : Array[(@callers.ScopeId, @callers.ScopeId)],
) -> @callers.ScopeId? {
  if is_scope_binding_def(target) {
    parent_scope_of(target.scope, enclosing)
  } else {
    Some(target.scope)
  }
}

///|
/// A conflict between two source ranges: `at` is where the rename is reported,
/// `related` the binding on the other side, explained by `related_message`.
fn rename_conflict(
  source_id : @diagnostic.SourceId,
  code : String,
  message : String,
  severity~ : @diagnostic.DiagnosticSeverity = Error,
  at~ : (Int32, Int32),
  related~ : (Int32, Int32),
  related_message : String,
  notes~ : Array[String] = [],
) -> @diagnostic.Diagnostic {
  let span = (range : (Int32, Int32)) => {
    @diagnostic.SourceSpan(source_id, text_range_or_abort(range.0, range.1))
  }
  @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("rename"),
    severity~,
    message~,
    code=@diagnostic.DiagnosticCode(code),
    labels=[
      @diagnostic.DiagnosticLabel(Primary, span(at)),
      @diagnostic.DiagnosticLabel(
        Secondary,
        span(related),
        message=related_message,
      ),
    ],
    notes~,
  )
}

///|
fn text_range_or_abort(start : Int32, end : Int32) -> @diagnostic.TextRange {
  try @diagnostic.TextRange::from_offsets(start, end) catch {
    _ => abort("rename: invalid diagnostic range")
  } noraise {
    range => range
  }
}
