// Private reactive MarkdownIR shell.
//
// Local interpretation and reference resolution are keyed by structurally
// reusable CST nodes. Absolute placement and contextual recovery remain in the
// terminal document computation.

///|
#derive(Eq)
priv struct ReactiveMarkdownDocumentRoot {
  cst : @seam.CstNode
  start : Int32
}

///|
#derive(Eq)
priv struct ReactiveMarkdownBlockSlot {
  cst : @seam.CstNode
  start : Int32
  document_child_index : Int32
}

///|
/// Compare the root first to reject structural changes before scanning blocks.
/// Equal roots still compare origins and the complete block layout.
#derive(Eq)
priv struct ReactiveMarkdownDocumentLayout {
  root_cst : @seam.CstNode
  origin : Origin
  blocks : Array[ReactiveMarkdownBlockSlot]
}

///|
/// Compare the root first to avoid recursive MarkdownIR equality after edits.
/// Equal roots still compare the complete semantic value.
#derive(Eq)
priv struct ReactiveMarkdownDocument {
  root_cst : @seam.CstNode
  value : Node
}

///|
/// Coherent parser input consumed by the keyed MarkdownIR shell.
///
/// Both parser facades normalize their complete snapshot into this private
/// value so source, syntax, and diagnostics cannot come from different parser
/// revisions.
#derive(Eq)
priv struct ReactiveMarkdownSnapshot {
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : @loom.DiagnosticSet
}

///|
priv struct ReactiveKeyedMarkdownIRCounters {
  enabled : Bool
  mut local_lowering : Int32
  mut label_projection : Int32
  mut block_resolution : Int32
  mut placement : Int32
  mut contextual_fallback : Int32
}

///|
#derive(Eq, Debug)
#warnings("-unused_value")
priv struct ReactiveKeyedMarkdownIRCounterSnapshot {
  local_lowering : Int32
  label_projection : Int32
  block_resolution : Int32
  placement : Int32
  contextual_fallback : Int32
}

///|
#derive(Eq, Debug)
priv struct ReactiveKeyedMarkdownIRMapSweep {
  before : Int32
  removed : Int32
  after : Int32
}

///|
#derive(Eq, Debug)
#warnings("-unused_value")
priv struct ReactiveKeyedMarkdownIRCacheSweep {
  resolved : ReactiveKeyedMarkdownIRMapSweep
  plan : ReactiveKeyedMarkdownIRMapSweep
  definition : ReactiveKeyedMarkdownIRMapSweep
}

///|
priv struct ReactiveKeyedMarkdownIR {
  scope : @incr.Scope
  source_id : @diagnostic.SourceId
  snapshot_view : @incr.Derived[ReactiveMarkdownSnapshot]
  document_layout : @incr.Derived[ReactiveMarkdownDocumentLayout]
  plan_by_cst : @incr.DerivedMap[@seam.CstNode, LocalBlockPlan]
  definition_by_label : @incr.DerivedMap[String, LinkReferenceDefinition?]
  resolved_by_cst : @incr.DerivedMap[@seam.CstNode, ResolvedLocalBlock]
  watch : @incr.Watch[ReactiveMarkdownDocument]?
  counters : ReactiveKeyedMarkdownIRCounters
}

///|
fn is_local_unresolved_flow_block(node : @seam.SyntaxNode) -> Bool {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  match kind {
    @syntax.HeadingNode
    | @syntax.ParagraphNode
    | @syntax.BlockQuoteNode
    | @syntax.UnorderedListNode
    | @syntax.OrderedListNode
    | @syntax.CodeBlockNode
    | @syntax.HtmlBlockNode
    | @syntax.ThematicBreakNode
    | @syntax.ErrorNode => true
    _ => false
  }
}

///|
fn reactive_markdown_document_root(
  syntax : @seam.SyntaxNode,
) -> ReactiveMarkdownDocumentRoot {
  let root = syntax_root(syntax)
  { cst: root.cst_node(), start: root.start(), }
}

///|
fn reactive_markdown_syntax_root(
  root : ReactiveMarkdownDocumentRoot,
) -> @seam.SyntaxNode {
  @seam.SyntaxNode(root.cst, offset=root.start)
}

///|
fn reactive_markdown_document_layout(
  root : ReactiveMarkdownDocumentRoot,
) -> ReactiveMarkdownDocumentLayout {
  let syntax = reactive_markdown_syntax_root(root)
  let blocks : Array[ReactiveMarkdownBlockSlot] = []
  for child_index, child in syntax.children() {
    if is_local_unresolved_flow_block(child) {
      blocks.push({
        cst: child.cst_node(),
        start: child.start(),
        document_child_index: child_index,
      })
    }
  }
  { root_cst: root.cst, origin: origin_from_node(syntax), blocks, }
}

///|
fn reactive_markdown_contextual_block(
  source_id : @diagnostic.SourceId,
  snapshot_view : @incr.Derived[ReactiveMarkdownSnapshot],
  definition_by_label : @incr.DerivedMap[String, LinkReferenceDefinition?],
  slot : ReactiveMarkdownBlockSlot,
) -> ResolvedLocalBlock {
  let snapshot = snapshot_view.get_or_abort()
  let current_root = reactive_markdown_syntax_root(
    reactive_markdown_document_root(snapshot.syntax),
  )
  let current_block = match current_root.nth_child(slot.document_child_index) {
    Some(block) => block
    None => abort("reactive Markdown layout child index is stale")
  }
  guard current_block.cst_node() == slot.cst else {
    abort("reactive Markdown child does not match its CST key")
  }
  lower_contextual_resolved_block(
    source_id,
    current_block,
    snapshot.source,
    label => definition_by_label.get_or_abort(label),
    origin => diagnostics_in_origin(source_id, snapshot.diagnostics, origin),
  )
}

///|
fn reactive_markdown_resolve_slot(
  source_id : @diagnostic.SourceId,
  snapshot_view : @incr.Derived[ReactiveMarkdownSnapshot],
  definition_by_label : @incr.DerivedMap[String, LinkReferenceDefinition?],
  resolved_by_cst : @incr.DerivedMap[@seam.CstNode, ResolvedLocalBlock],
  counters : ReactiveKeyedMarkdownIRCounters,
  slot : ReactiveMarkdownBlockSlot,
) -> ResolvedLocalBlock {
  let local_result = resolved_by_cst.get_or_abort(slot.cst)
  guard resolved_local_block_requires_context(local_result) else {
    return local_result
  }
  if counters.enabled {
    counters.contextual_fallback += 1
  }
  reactive_markdown_contextual_block(
    source_id, snapshot_view, definition_by_label, slot,
  )
}

///|
#warnings("-unused_value")
fn attach_reactive_keyed_markdown_ir_from_snapshot(
  source_id : @diagnostic.SourceId,
  scope : @incr.Scope,
  snapshot_view : @incr.Derived[ReactiveMarkdownSnapshot],
  counters_enabled : Bool,
  root_document : Bool,
) -> ReactiveKeyedMarkdownIR {
  let counters : ReactiveKeyedMarkdownIRCounters = {
    enabled: counters_enabled,
    local_lowering: 0,
    label_projection: 0,
    block_resolution: 0,
    placement: 0,
    contextual_fallback: 0,
  }
  // Contextual recovery is a dynamic branch. Keep its coherent parser input
  // alive even while valid documents do not depend on it.
  ignore(scope.watch(snapshot_view))
  let document_root = scope.derived(
    () => reactive_markdown_document_root(snapshot_view.get_or_abort().syntax),
    label="markdown_ir_document_root",
  )
  let document_layout = scope.derived(
    () => reactive_markdown_document_layout(document_root.get_or_abort()),
    label="markdown_ir_document_layout",
  )
  let definition_index = scope.derived(
    () => {
      collect_link_reference_definitions(
        reactive_markdown_syntax_root(document_root.get_or_abort()),
      )
    },
    label="markdown_ir_definition_index",
  )
  // A document revision with no reference users does not read the definition
  // index. Keep the lazy branch alive so a later revision can create its first
  // definition-map entry after an intervening collection.
  ignore(scope.watch(definition_index))
  let definition_by_label = scope.derived_map(
    label => {
      if counters.enabled {
        counters.label_projection += 1
      }
      definition_index.get_or_abort().lookup(label)
    },
    label="markdown_ir_definition_by_label",
  )
  let plan_by_cst = scope.derived_map(
    cst => {
      if counters.enabled {
        counters.local_lowering += 1
      }
      lower_local_unresolved_block(source_id, cst)
    },
    label="markdown_ir_local_plan_by_cst",
  )
  let resolved_by_cst = scope.derived_map(
    cst => {
      if counters.enabled {
        counters.block_resolution += 1
      }
      resolve_local_block(plan_by_cst.get_or_abort(cst), label => {
        definition_by_label.get_or_abort(label)
      })
    },
    label="markdown_ir_resolved_by_cst",
  )
  let document = scope.derived(
    () => {
      let layout = document_layout.get_or_abort()
      let children : Array[Node] = []
      for slot in layout.blocks {
        let resolved = reactive_markdown_resolve_slot(
          source_id, snapshot_view, definition_by_label, resolved_by_cst, counters,
          slot,
        )
        if counters.enabled {
          counters.placement += 1
        }
        children.push(place_resolved_local_block(resolved, slot.start))
      }
      {
        root_cst: layout.root_cst,
        value: Node::document(children, layout.origin),
      }
    },
    label="markdown_ir_reactive_keyed_document",
  )
  let watch = if root_document { Some(scope.watch(document)) } else { None }
  {
    scope,
    source_id,
    snapshot_view,
    document_layout,
    plan_by_cst,
    definition_by_label,
    resolved_by_cst,
    watch,
    counters,
  }
}

///|
fn attach_reactive_keyed_markdown_ir_with_counters(
  parser : @reactive.ReactiveParser,
  counters_enabled : Bool,
  root_document : Bool,
) -> ReactiveKeyedMarkdownIR {
  let scope = @incr.Scope::new(parser.runtime())
  let parser_snapshot = parser.snapshot()
  let snapshot_view = scope.derived(
    () => {
      let snapshot = parser_snapshot.get_or_abort()
      {
        source: snapshot.source,
        syntax: snapshot.syntax,
        diagnostics: snapshot.diagnostics,
      }
    },
    label="markdown_ir_coherent_syntax_snapshot",
  )
  attach_reactive_keyed_markdown_ir_from_snapshot(
    parser_snapshot.read_or_abort().source_id,
    scope,
    snapshot_view,
    counters_enabled,
    root_document,
  )
}

///|
#warnings("-unused_value")
fn attach_reactive_keyed_markdown_ir(
  parser : @reactive.ReactiveParser,
) -> ReactiveKeyedMarkdownIR {
  attach_reactive_keyed_markdown_ir_with_counters(parser, false, true)
}

///|
fn attach_reactive_keyed_markdown_ir_for_projection(
  parser : @reactive.ReactiveParser,
) -> ReactiveKeyedMarkdownIR {
  // The @ast.Block projection installs its own terminal Watch before returning.
  // Leaving the full positioned MarkdownIR unrooted prevents its stale
  // dependency set from retaining the previous editor revision at collection.
  attach_reactive_keyed_markdown_ir_with_counters(parser, false, false)
}

///|
#warnings("-unused_value")
fn attach_instrumented_reactive_keyed_markdown_ir(
  parser : @reactive.ReactiveParser,
) -> ReactiveKeyedMarkdownIR {
  attach_reactive_keyed_markdown_ir_with_counters(parser, true, true)
}

///|
#warnings("-unused_value")
fn ReactiveKeyedMarkdownIR::read(self : ReactiveKeyedMarkdownIR) -> Node {
  match self.watch {
    Some(watch) => watch.read_or_abort().value
    None => abort("reactive MarkdownIR has no terminal document watch")
  }
}

///|
#warnings("-unused_value")
fn ReactiveKeyedMarkdownIR::counter_snapshot(
  self : ReactiveKeyedMarkdownIR,
) -> ReactiveKeyedMarkdownIRCounterSnapshot {
  {
    local_lowering: self.counters.local_lowering,
    label_projection: self.counters.label_projection,
    block_resolution: self.counters.block_resolution,
    placement: self.counters.placement,
    contextual_fallback: self.counters.contextual_fallback,
  }
}

///|
#warnings("-unused_value")
fn ReactiveKeyedMarkdownIR::reset_counters(
  self : ReactiveKeyedMarkdownIR,
) -> Unit {
  self.counters.local_lowering = 0
  self.counters.label_projection = 0
  self.counters.block_resolution = 0
  self.counters.placement = 0
  self.counters.contextual_fallback = 0
}

///|
#warnings("-unused_value")
/// White-box stale collection for a rooted MarkdownIR shell.
///
/// This helper calls `read()` and therefore requires construction with a
/// terminal document watch. Projection attachments use their @ast.Block watch and
/// `Scope::collect()` directly instead.
fn ReactiveKeyedMarkdownIR::collect_stale(
  self : ReactiveKeyedMarkdownIR,
) -> ReactiveKeyedMarkdownIRCacheSweep {
  ignore(self.read())
  let resolved_before = self.resolved_by_cst.cache_len()
  let plan_before = self.plan_by_cst.cache_len()
  let definition_before = self.definition_by_label.cache_len()
  self.scope.collect()
  let resolved_after = self.resolved_by_cst.cache_len()
  let plan_after = self.plan_by_cst.cache_len()
  let definition_after = self.definition_by_label.cache_len()
  {
    resolved: {
      before: resolved_before,
      removed: resolved_before - resolved_after,
      after: resolved_after,
    },
    plan: {
      before: plan_before,
      removed: plan_before - plan_after,
      after: plan_after,
    },
    definition: {
      before: definition_before,
      removed: definition_before - definition_after,
      after: definition_after,
    },
  }
}

///|
#warnings("-unused_value")
fn ReactiveKeyedMarkdownIR::dispose(self : ReactiveKeyedMarkdownIR) -> Unit {
  self.scope.dispose()
}

///|
/// Reactive IR session attached to a caller-owned live parser.
pub struct ReactiveSession {
  priv shell : ReactiveKeyedMarkdownIR
}

///|
pub fn ReactiveSession::ReactiveSession(
  parser : @reactive.ReactiveParser,
) -> ReactiveSession {
  { shell: attach_reactive_keyed_markdown_ir(parser) }
}

///|
pub fn ReactiveSession::read(self : ReactiveSession) -> Node {
  self.shell.read()
}

///|
pub fn ReactiveSession::collect(self : ReactiveSession) -> Unit {
  self.shell.scope.collect()
}

///|
pub fn ReactiveSession::dispose(self : ReactiveSession) -> Unit {
  self.shell.dispose()
}
