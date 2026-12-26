///|
/// Errors raised when constructing a `TreeExportSpec`.
#derive(Eq, @debug.Debug)
pub(all) suberror TreeExportSpecError {
  EmptyKinds
  NegativeRawKind(RawKind)
  DuplicateRawKind(RawKind)
  UnknownTopKind(RawKind)
  UnknownBracketKind(RawKind)
  UnknownSkipKind(RawKind)
}

///|
/// Errors raised when exporting a `SyntaxNode` to a `FlatTree`.
#derive(Eq, @debug.Debug)
pub(all) suberror TreeExportError {
  UnmappedRootKind(RawKind)
}

///|
priv struct TreeExportNode {
  id : Int32
  name : String
  is_top : Bool
  is_error : Bool
  opened_by : Array[String]
  closed_by : Array[String]
}

///|
/// Structural export specification mapping grammar `RawKind`s to 1-based
/// `@lezer/common`-compatible node type IDs (`1..=N`, reserving `0` for
/// `NodeType.none`).
///
/// Internal table encoding in `ids` (indexed by `RawKind`):
/// - `> 0`: mapped 1-based exported node type ID
/// - `-1`: intentionally skipped (e.g. whitespace or EOF tokens)
/// - `0`: unmapped
struct TreeExportSpec {
  ids : FixedArray[Int32]
  top_id : Int32
  nodes : Array[TreeExportNode]
}

///|
/// Metadata returned by `TreeExportSpec::export_flat_tree_into`.
#derive(Eq, @debug.Debug)
#valtype
pub struct FlatTreeMeta {
  top_id : Int32
  length : Int32
}

///|
/// Flat postfix 4-tuple tree encoding compatible with `@lezer/common`'s
/// `Tree.build({ buffer, nodeSet, topID, length })`.
///
/// Each emitted non-root node or token appends `[type_id, start, end, size]`
/// where `size = 4 + sum(child_sizes)`. The root node is excluded from
/// `buffer`; its type ID is `top_id` and its span end is `length`.
#derive(Eq, @debug.Debug)
pub struct FlatTree {
  top_id : Int32
  length : Int32
  buffer : FixedArray[Int32]
}

///|
fn push_unique_string(arr : Array[String], value : String) -> Unit {
  if !arr.contains(value) {
    arr.push(value)
  }
}

///|
/// Build a `TreeExportSpec` from a grammar's syntax kinds, root kind, and
/// `SyntaxPolicy`.
///
/// - Error / incomplete flags are derived from `policy`.
/// - `skip` lists kinds from `kinds` that should be intentionally omitted from
///   the exported node table and tree buffer (e.g., whitespace and EOF tokens).
/// - `brackets` registers `(open, close)` pairs, populating `closedBy` on the
///   opening node and `openedBy` on the closing node with their node names.
pub fn[K : ToRawKind + Show] TreeExportSpec::TreeExportSpec(
  kinds~ : ArrayView[K],
  top~ : K,
  policy~ : SyntaxPolicy = SyntaxPolicy(),
  skip~ : ArrayView[K] = [],
  brackets~ : ArrayView[(K, K)] = [],
) -> TreeExportSpec raise TreeExportSpecError {
  if kinds.is_empty() {
    raise EmptyKinds
  }
  let top_raw = ToRawKind::to_raw(top)
  let declared : Map[RawKind, Unit] = Map([])
  let mut max_raw : Int32 = -1
  for kind in kinds {
    let raw = ToRawKind::to_raw(kind)
    let RawKind(raw_int) = raw
    if raw_int < 0 {
      raise NegativeRawKind(raw)
    }
    if declared.contains(raw) {
      raise DuplicateRawKind(raw)
    }
    declared.set(raw, ())
    if raw_int > max_raw {
      max_raw = raw_int
    }
  }
  let skipped : Map[RawKind, Unit] = Map([])
  for kind in skip {
    let raw = ToRawKind::to_raw(kind)
    if !declared.contains(raw) {
      raise UnknownSkipKind(raw)
    }
    skipped.set(raw, ())
  }
  let ids = FixedArray::make(max_raw + 1, (0 : Int32))
  let nodes : Array[TreeExportNode] = []
  let mut top_id : Int32 = 0
  for kind in kinds {
    let raw = ToRawKind::to_raw(kind)
    let RawKind(raw_int) = raw
    if skipped.contains(raw) {
      ids[raw_int] = -1
      continue
    }
    let id = nodes.length() + 1
    ids[raw_int] = id
    let is_top = raw == top_raw
    if is_top {
      top_id = id
    }
    nodes.push({
      id,
      name: Show::to_string(kind),
      is_top,
      is_error: policy.is_error_or_incomplete(raw),
      opened_by: [],
      closed_by: [],
    })
  }
  if top_id == 0 {
    raise UnknownTopKind(top_raw)
  }
  for pair in brackets {
    let (open_k, close_k) = pair
    let open_raw = ToRawKind::to_raw(open_k)
    let close_raw = ToRawKind::to_raw(close_k)
    let RawKind(open_int) = open_raw
    let RawKind(close_int) = close_raw
    let open_id = if open_int >= 0 && open_int < ids.length() {
      ids[open_int]
    } else {
      0
    }
    let close_id = if close_int >= 0 && close_int < ids.length() {
      ids[close_int]
    } else {
      0
    }
    if open_id <= 0 {
      raise UnknownBracketKind(open_raw)
    }
    if close_id <= 0 {
      raise UnknownBracketKind(close_raw)
    }
    let open_node = nodes[open_id - 1]
    let close_node = nodes[close_id - 1]
    push_unique_string(open_node.closed_by, close_node.name)
    push_unique_string(close_node.opened_by, open_node.name)
  }
  { ids, top_id, nodes, }
}

///|
fn TreeExportSpec::lookup_entry(self : TreeExportSpec, raw : RawKind) -> Int32 {
  let RawKind(raw_int) = raw
  if raw_int >= 0 && raw_int < self.ids.length() {
    self.ids[raw_int]
  } else {
    0
  }
}

///|
/// Return the 1-based exported node type ID for the root (`top`) kind.
pub fn TreeExportSpec::top_id(self : TreeExportSpec) -> Int32 {
  self.top_id
}

///|
/// Return the number of exported node types (excluding `0` / `NodeType.none`).
pub fn TreeExportSpec::node_count(self : TreeExportSpec) -> Int32 {
  self.nodes.length()
}

///|
/// Look up the 1-based exported node type ID for `raw`, or `None` if unmapped
/// or intentionally skipped.
pub fn TreeExportSpec::node_id(self : TreeExportSpec, raw : RawKind) -> Int32? {
  let id = self.lookup_entry(raw)
  if id > 0 {
    Some(id)
  } else {
    None
  }
}

///|
/// Serialize the node table specification to `Json` for building a
/// `@lezer/common` `NodeSet`.
///
/// Shape:
/// `{ "topId": Int, "nodes": [{ "id": Int, "name": String, "top"?: true, "error"?: true, "openedBy"?: [String], "closedBy"?: [String] }] }`
pub fn TreeExportSpec::to_json(self : TreeExportSpec) -> Json {
  let nodes_json : Array[Json] = Array(capacity=self.nodes.length())
  for node in self.nodes {
    let obj : Map[String, Json] = Map([
      ("id", Json::number(node.id.to_double())),
      ("name", Json::string(node.name)),
    ])
    if node.is_top {
      obj.set("top", Json::boolean(true))
    }
    if node.is_error {
      obj.set("error", Json::boolean(true))
    }
    if !node.opened_by.is_empty() {
      obj.set("openedBy", Json::array(node.opened_by.map(Json::string)))
    }
    if !node.closed_by.is_empty() {
      obj.set("closedBy", Json::array(node.closed_by.map(Json::string)))
    }
    nodes_json.push(Json::object(obj))
  }
  Json::object(
    Map([
      ("topId", Json::number(self.top_id.to_double())),
      ("nodes", Json::array(nodes_json)),
    ]),
  )
}

///|
/// Walk `syntax` directly and return all distinct `RawKind`s encountered that
/// are neither mapped nor listed in `skip`.
pub fn TreeExportSpec::unmapped_kinds(
  self : TreeExportSpec,
  syntax : SyntaxNode,
) -> Array[RawKind] {
  let missing : Array[RawKind] = []
  let seen : Map[RawKind, Unit] = Map([])
  fn check_kind(raw : RawKind) -> Unit {
    if self.lookup_entry(raw) != 0 {
      return
    }
    if !seen.contains(raw) {
      seen.set(raw, ())
      missing.push(raw)
    }
  }
  fn walk(cst : CstNode) -> Unit {
    check_kind(cst.kind)
    for elem in cst.children {
      match elem {
        CstElement::Token(tok) => check_kind(tok.kind)
        CstElement::Node(child) => walk(child)
      }
    }
  }
  walk(syntax.cst)
  missing
}

///|
fn walk_unbounded(
  spec : TreeExportSpec,
  cst : CstNode,
  node_offset : Int32,
  out : Array[Int32],
) -> Int32 {
  let mut pos = node_offset
  let mut total_size : Int32 = 0
  for elem in cst.children {
    match elem {
      CstElement::Token(tok) => {
        let elem_end = pos + tok.text_len()
        let id = spec.lookup_entry(tok.kind)
        if id > 0 {
          out.push(id)
          out.push(pos)
          out.push(elem_end)
          out.push(4)
          total_size = total_size + 4
        }
        pos = elem_end
      }
      CstElement::Node(child) => {
        let child_end = pos + child.text_len
        let id = spec.lookup_entry(child.kind)
        let children_size = walk_unbounded(spec, child, pos, out)
        if id > 0 {
          let size = 4 + children_size
          out.push(id)
          out.push(pos)
          out.push(child_end)
          out.push(size)
          total_size = total_size + size
        } else {
          total_size = total_size + children_size
        }
        pos = child_end
      }
    }
  }
  total_size
}

///|
fn walk_range(
  spec : TreeExportSpec,
  cst : CstNode,
  node_offset : Int32,
  start : Int32?,
  end : Int32?,
  out : Array[Int32],
) -> Int32 {
  let (start_idx, start_offset) = match
    first_child_in_range(cst, node_offset, start) {
    Some(pair) => pair
    None => return 0
  }
  let mut pos = start_offset
  let mut total_size : Int32 = 0
  let children = cst.children
  for i = start_idx; i < children.length(); i = i + 1 {
    match end {
      Some(e) => if pos >= e { break }
      None => ()
    }
    match children[i] {
      CstElement::Token(tok) => {
        let elem_end = pos + tok.text_len()
        if span_intersects_range(pos, elem_end, start, end) {
          let id = spec.lookup_entry(tok.kind)
          if id > 0 {
            out.push(id)
            out.push(pos)
            out.push(elem_end)
            out.push(4)
            total_size = total_size + 4
          }
        }
        pos = elem_end
      }
      CstElement::Node(child) => {
        let child_end = pos + child.text_len
        if may_contain_range(child, pos, start, end) {
          let id = spec.lookup_entry(child.kind)
          let children_size = walk_range(spec, child, pos, start, end, out)
          if id > 0 &&
            (
              children_size > 0 ||
              span_intersects_range(pos, child_end, start, end)
            ) {
            let size = 4 + children_size
            out.push(id)
            out.push(pos)
            out.push(child_end)
            out.push(size)
            total_size = total_size + size
          } else {
            total_size = total_size + children_size
          }
        }
        pos = child_end
      }
    }
  }
  total_size
}

///|
/// Export `syntax` into a caller-owned reusable `out` buffer in postfix
/// 4-tuple format (`[type_id, start, end, size]`), clearing `out` first.
///
/// Walks the underlying `CstNode` directly with zero intermediate `SyntaxNode`
/// allocations. When `start` or `end` is provided, subtrees outside `[start, end)`
/// are pruned via `CstNode::child_reaching`.
///
/// Raises `TreeExportError::UnmappedRootKind` if `syntax.kind()` is not mapped
/// by this spec (leaving `out` untouched).
pub fn TreeExportSpec::export_flat_tree_into(
  self : TreeExportSpec,
  syntax : SyntaxNode,
  out : Array[Int32],
  start? : Int32,
  end? : Int32,
) -> FlatTreeMeta raise TreeExportError {
  let top_id = self.lookup_entry(syntax.cst.kind)
  if top_id <= 0 {
    raise UnmappedRootKind(syntax.cst.kind)
  }
  out.clear()
  match (start, end) {
    (None, None) => ignore(walk_unbounded(self, syntax.cst, syntax.offset, out))
    _ =>
      if !is_empty_range(start, end) &&
        may_contain_range(syntax.cst, syntax.offset, start, end) {
        ignore(walk_range(self, syntax.cst, syntax.offset, start, end, out))
      }
  }
  { top_id, length: syntax.end(), }
}

///|
/// Export `syntax` to an immutable `FlatTree` ready for `@lezer/common`'s
/// `Tree.build({ buffer, nodeSet, topID, length })`.
///
/// Raises `TreeExportError::UnmappedRootKind` if `syntax.kind()` is not mapped
/// by this spec.
pub fn TreeExportSpec::export_flat_tree(
  self : TreeExportSpec,
  syntax : SyntaxNode,
  start? : Int32,
  end? : Int32,
) -> FlatTree raise TreeExportError {
  let out : Array[Int32] = []
  let meta = self.export_flat_tree_into(syntax, out, start?, end?)
  let buffer = FixedArray::from_array(out)
  { top_id: meta.top_id, length: meta.length, buffer, }
}
