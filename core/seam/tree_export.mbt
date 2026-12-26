///|
/// Errors raised when constructing a `TreeExportSpec`.
#derive(Eq, @debug.Debug)
pub(all) suberror TreeExportSpecError {
  EmptyKinds
  DuplicateRawKind(RawKind)
  UnknownTopKind(RawKind)
  UnknownBracketKind(RawKind)
}

///|
/// Maximum non-negative `RawKind` value stored in the O(1) dense lookup table.
/// Kinds outside `0..=MaxDenseRawKind` fall back to `sparse_ids`.
const MaxDenseRawKind : Int32 = 4096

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
/// Built once per grammar and reused across all `export_flat_tree` /
/// `export_flat_tree_into` calls.
struct TreeExportSpec {
  dense_ids : FixedArray[Int32]
  sparse_ids : Map[RawKind, Int32]
  top_id : Int32
  nodes : Array[TreeExportNode]
  policy : SyntaxPolicy
  skip_trivia : Bool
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
/// - Error / incomplete flags are derived directly from `policy`.
/// - When `skip_trivia` is `true` (default), kinds classified as trivia by
///   `policy` are omitted from the node table and skipped during export.
/// - `brackets` registers `(open, close)` pairs, populating `closedBy` on the
///   opening node and `openedBy` on the closing node with their node names.
pub fn[K : ToRawKind + Show] TreeExportSpec::TreeExportSpec(
  kinds~ : ArrayView[K],
  top~ : K,
  policy~ : SyntaxPolicy = SyntaxPolicy(),
  brackets~ : ArrayView[(K, K)] = [],
  skip_trivia~ : Bool = true,
) -> TreeExportSpec raise TreeExportSpecError {
  if kinds.is_empty() {
    raise EmptyKinds
  }
  let top_raw = ToRawKind::to_raw(top)
  let seen : Map[RawKind, Int32] = Map([])
  let nodes : Array[TreeExportNode] = []
  let mut max_dense : Int32 = -1
  let mut top_id : Int32 = 0
  for kind in kinds {
    let raw = ToRawKind::to_raw(kind)
    if seen.contains(raw) {
      raise DuplicateRawKind(raw)
    }
    if skip_trivia && policy.is_trivia(raw) && raw != top_raw {
      continue
    }
    let id = nodes.length() + 1
    seen.set(raw, id)
    let RawKind(raw_int) = raw
    if raw_int >= 0 && raw_int <= MaxDenseRawKind && raw_int > max_dense {
      max_dense = raw_int
    }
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
  let dense_ids = FixedArray::make(max_dense + 1, (0 : Int32))
  let sparse_ids : Map[RawKind, Int32] = Map([])
  seen.each(fn(raw, id) {
    let RawKind(raw_int) = raw
    if raw_int >= 0 && raw_int <= max_dense {
      dense_ids[raw_int] = id
    } else {
      sparse_ids.set(raw, id)
    }
  })
  for pair in brackets {
    let (open_k, close_k) = pair
    let open_raw = ToRawKind::to_raw(open_k)
    let close_raw = ToRawKind::to_raw(close_k)
    let open_id = match seen.get(open_raw) {
      Some(id) => id
      None => raise UnknownBracketKind(open_raw)
    }
    let close_id = match seen.get(close_raw) {
      Some(id) => id
      None => raise UnknownBracketKind(close_raw)
    }
    let open_node = nodes[open_id - 1]
    let close_node = nodes[close_id - 1]
    push_unique_string(open_node.closed_by, close_node.name)
    push_unique_string(close_node.opened_by, open_node.name)
  }
  { dense_ids, sparse_ids, top_id, nodes, policy, skip_trivia, }
}

///|
fn TreeExportSpec::lookup_id(self : TreeExportSpec, raw : RawKind) -> Int32 {
  let RawKind(raw_int) = raw
  if raw_int >= 0 && raw_int < self.dense_ids.length() {
    self.dense_ids[raw_int]
  } else {
    match self.sparse_ids.get(raw) {
      Some(id) => id
      None => 0
    }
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
/// (or skipped as trivia).
pub fn TreeExportSpec::node_id(self : TreeExportSpec, raw : RawKind) -> Int32? {
  let id = self.lookup_id(raw)
  if id == 0 {
    None
  } else {
    Some(id)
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
/// Serialize the node table specification to a JSON string, suitable for
/// direct JS/Wasm FFI consumption via `JSON.parse(...)`.
pub fn TreeExportSpec::to_json_string(self : TreeExportSpec) -> String {
  self.to_json().stringify()
}

///|
/// Walk `syntax` directly and return all distinct `RawKind`s encountered that
/// are not mapped by this spec (excluding trivia when `skip_trivia` is `true`).
pub fn TreeExportSpec::unmapped_kinds(
  self : TreeExportSpec,
  syntax : SyntaxNode,
) -> Array[RawKind] {
  let missing : Array[RawKind] = []
  let seen : Map[RawKind, Unit] = Map([])
  fn check_kind(raw : RawKind) -> Unit {
    if self.lookup_id(raw) != 0 {
      return
    }
    if self.skip_trivia && self.policy.is_trivia(raw) {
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
        let id = spec.lookup_id(tok.kind)
        if id != 0 {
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
        let id = spec.lookup_id(child.kind)
        let children_size = walk_unbounded(spec, child, pos, out)
        if id != 0 {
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
          let id = spec.lookup_id(tok.kind)
          if id != 0 {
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
          let id = spec.lookup_id(child.kind)
          let children_size = walk_range(spec, child, pos, start, end, out)
          if id != 0 &&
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
/// Returns the resolved 1-based root `top_id`.
pub fn TreeExportSpec::export_flat_tree_into(
  self : TreeExportSpec,
  syntax : SyntaxNode,
  out : Array[Int32],
  start? : Int32,
  end? : Int32,
) -> Int32 {
  out.clear()
  let resolved_top = match self.lookup_id(syntax.cst.kind) {
    0 => self.top_id
    id => id
  }
  match (start, end) {
    (None, None) => ignore(walk_unbounded(self, syntax.cst, syntax.offset, out))
    _ =>
      if !is_empty_range(start, end) &&
        may_contain_range(syntax.cst, syntax.offset, start, end) {
        ignore(walk_range(self, syntax.cst, syntax.offset, start, end, out))
      }
  }
  resolved_top
}

///|
/// Export `syntax` to an immutable `FlatTree` ready for `@lezer/common`'s
/// `Tree.build({ buffer, nodeSet, topID, length })`.
pub fn TreeExportSpec::export_flat_tree(
  self : TreeExportSpec,
  syntax : SyntaxNode,
  start? : Int32,
  end? : Int32,
) -> FlatTree {
  let out : Array[Int32] = []
  let top_id = self.export_flat_tree_into(syntax, out, start?, end?)
  let buffer = FixedArray::from_array(out)
  { top_id, length: syntax.end(), buffer, }
}
