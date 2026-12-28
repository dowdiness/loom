///|
/// Maximum supported `RawKind` value for `TreeExportSpec`'s dense lookup table.
const MaxRawKind : Int32 = 65535

///|
/// Maximum number of exported node types supported by `@lezer/common`'s
/// `Uint16Array` `TreeBuffer` (`1..=65535`, with `0` reserved for `NodeType.none`).
const MaxExportedNodeTypes : Int32 = 65535

///|
/// Errors raised when constructing a `TreeExportSpec`.
#derive(Eq, @debug.Debug)
pub(all) suberror TreeExportSpecError {
  EmptyKinds
  RawKindOutOfRange(RawKind)
  DuplicateRawKind(RawKind)
  UnknownTopKind(RawKind)
  UnknownBracketKind(RawKind)
  UnknownSkipKind(RawKind)
  TooManyNodeTypes(Int32)
}

///|
/// Errors raised when exporting a `CstNode` to a `FlatTree`.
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
/// - `> 0`: mapped 1-based exported node type ID (`1..=65535`)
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
/// - `RawKind` values must be in `0..=65535`, and at most `65535` non-skipped
///   node types may be exported (matching `@lezer/common`'s 16-bit type IDs).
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
    if raw_int < 0 || raw_int > MaxRawKind {
      raise RawKindOutOfRange(raw)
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
  let exported_count = declared.length() - skipped.length()
  if exported_count > MaxExportedNodeTypes {
    raise TooManyNodeTypes(exported_count)
  }
  let ids = FixedArray::make(max_raw + 1, (0 : Int32))
  let nodes : Array[TreeExportNode] = Array(capacity=exported_count)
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
#valtype
priv struct UnmappedFrame {
  children : Array[CstElement]
  index : Int32
}

///|
/// Iteratively walk `cst` directly and return all distinct `RawKind`s
/// encountered that are neither mapped nor listed in `skip`.
pub fn TreeExportSpec::unmapped_kinds(
  self : TreeExportSpec,
  cst : CstNode,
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
  check_kind(cst.kind)
  let stack : Array[UnmappedFrame] = [{ children: cst.children, index: 0, }]
  while !stack.is_empty() {
    let top_idx = stack.length() - 1
    let frame = stack[top_idx]
    if frame.index >= frame.children.length() {
      ignore(stack.pop())
      continue
    }
    let elem = frame.children[frame.index]
    stack[top_idx] = { children: frame.children, index: frame.index + 1, }
    match elem {
      CstElement::Token(tok) => check_kind(tok.kind)
      CstElement::Node(child) => {
        check_kind(child.kind)
        if !child.children.is_empty() {
          stack.push({ children: child.children, index: 0, })
        }
      }
    }
  }
  missing
}

///|
#valtype
priv struct ExportFrame {
  children : Array[CstElement]
  index : Int32
  pos : Int32
  node_start : Int32
  node_end : Int32
  out_start : Int32
  node_id : Int32
}

///|
fn walk_unbounded(
  spec : TreeExportSpec,
  root : CstNode,
  out : Array[Int32],
) -> Unit {
  if root.children.is_empty() {
    return
  }
  let stack : Array[ExportFrame] = []
  let mut children = root.children
  let mut index : Int32 = 0
  let mut pos : Int32 = 0
  let mut node_start : Int32 = 0
  let mut node_end = root.text_len
  let mut out_start = out.length()
  let mut node_id : Int32 = 0
  for ;; {
    let len = children.length()
    let mut descended = false
    while index < len {
      match children[index] {
        CstElement::Token(tok) => {
          let elem_end = pos + tok.text_len()
          let id = spec.lookup_entry(tok.kind)
          if id > 0 {
            out.push(id)
            out.push(pos)
            out.push(elem_end)
            out.push(4)
          }
          pos = elem_end
          index = index + 1
        }
        CstElement::Node(child) => {
          let child_end = pos + child.text_len
          let id = spec.lookup_entry(child.kind)
          if child.children.is_empty() {
            if id > 0 {
              out.push(id)
              out.push(pos)
              out.push(child_end)
              out.push(4)
            }
            pos = child_end
            index = index + 1
          } else {
            stack.push({
              children,
              index: index + 1,
              pos: child_end,
              node_start,
              node_end,
              out_start,
              node_id,
            })
            children = child.children
            index = 0
            node_start = pos
            node_end = child_end
            out_start = out.length()
            node_id = id
            descended = true
            break
          }
        }
      }
    }
    if descended {
      continue
    }
    if node_id > 0 {
      let size = 4 + (out.length() - out_start)
      out.push(node_id)
      out.push(node_start)
      out.push(node_end)
      out.push(size)
    }
    match stack.pop() {
      Some(parent) => {
        children = parent.children
        index = parent.index
        pos = parent.pos
        node_start = parent.node_start
        node_end = parent.node_end
        out_start = parent.out_start
        node_id = parent.node_id
      }
      None => break
    }
  }
}

///|
fn walk_range(
  spec : TreeExportSpec,
  root : CstNode,
  start : Int32?,
  end : Int32?,
  out : Array[Int32],
) -> Unit {
  let (root_idx, root_pos) = match first_child_in_range(root, 0, start) {
    Some(pair) => pair
    None => return
  }
  let stack : Array[ExportFrame] = []
  let mut children = root.children
  let mut index = root_idx
  let mut pos = root_pos
  let mut node_start : Int32 = 0
  let mut node_end = root.text_len
  let mut out_start = out.length()
  let mut node_id : Int32 = 0
  for ;; {
    let len = children.length()
    let mut descended = false
    while index < len {
      match end {
        Some(e) => if pos >= e { break }
        None => ()
      }
      match children[index] {
        CstElement::Token(tok) => {
          let elem_end = pos + tok.text_len()
          if span_intersects_range(pos, elem_end, start, end) {
            let id = spec.lookup_entry(tok.kind)
            if id > 0 {
              out.push(id)
              out.push(pos)
              out.push(elem_end)
              out.push(4)
            }
          }
          pos = elem_end
          index = index + 1
        }
        CstElement::Node(child) => {
          let child_end = pos + child.text_len
          if may_contain_range(child, pos, start, end) {
            let id = spec.lookup_entry(child.kind)
            match first_child_in_range(child, pos, start) {
              Some((start_idx, start_offset)) => {
                stack.push({
                  children,
                  index: index + 1,
                  pos: child_end,
                  node_start,
                  node_end,
                  out_start,
                  node_id,
                })
                children = child.children
                index = start_idx
                node_start = pos
                pos = start_offset
                node_end = child_end
                out_start = out.length()
                node_id = id
                descended = true
                break
              }
              None =>
                if id > 0 && span_intersects_range(pos, child_end, start, end) {
                  out.push(id)
                  out.push(pos)
                  out.push(child_end)
                  out.push(4)
                }
            }
          }
          pos = child_end
          index = index + 1
        }
      }
    }
    if descended {
      continue
    }
    if node_id > 0 {
      let children_size = out.length() - out_start
      if children_size > 0 ||
        span_intersects_range(node_start, node_end, start, end) {
        let size = 4 + children_size
        out.push(node_id)
        out.push(node_start)
        out.push(node_end)
        out.push(size)
      }
    }
    match stack.pop() {
      Some(parent) => {
        children = parent.children
        index = parent.index
        pos = parent.pos
        node_start = parent.node_start
        node_end = parent.node_end
        out_start = parent.out_start
        node_id = parent.node_id
      }
      None => break
    }
  }
}

///|
/// Export `cst` into a caller-owned reusable `out` buffer in 0-relative
/// postfix 4-tuple format (`[type_id, start, end, size]`), clearing `out`
/// first. All emitted spans lie within `0..cst.text_len`, and the returned
/// `FlatTreeMeta.length` equals `cst.text_len`.
///
/// Walks `cst` iteratively with an explicit `#valtype` stack (stack-safe on
/// arbitrarily deep CSTs, zero intermediate `SyntaxNode` allocations). When
/// `start` or `end` is provided, bounds are interpreted in `cst`'s 0-relative
/// local coordinates (`0..cst.text_len`); out-of-bounds or partial-overlap
/// ranges are clamped naturally, empty/inverted/disjoint ranges return in O(1)
/// with an empty buffer, and subtrees outside `[start, end)` are pruned via
/// `CstNode::child_reaching`.
///
/// Raises `TreeExportError::UnmappedRootKind` if `cst.kind` is not mapped
/// by this spec (leaving `out` untouched).
pub fn TreeExportSpec::export_flat_tree_into(
  self : TreeExportSpec,
  cst : CstNode,
  out : Array[Int32],
  start? : Int32,
  end? : Int32,
) -> FlatTreeMeta raise TreeExportError {
  let top_id = self.lookup_entry(cst.kind)
  if top_id <= 0 {
    raise UnmappedRootKind(cst.kind)
  }
  out.clear()
  match (start, end) {
    (None, None) => walk_unbounded(self, cst, out)
    _ =>
      if !is_empty_range(start, end) && may_contain_range(cst, 0, start, end) {
        walk_range(self, cst, start, end, out)
      }
  }
  { top_id, length: cst.text_len, }
}

///|
/// Export `cst` to an immutable 0-relative `FlatTree` ready for
/// `@lezer/common`'s `Tree.build({ buffer, nodeSet, topID, length })`.
///
/// Optional `start` and `end` bounds are interpreted in `cst`'s 0-relative
/// local coordinates (`0..cst.text_len`), matching `export_flat_tree_into`.
///
/// Raises `TreeExportError::UnmappedRootKind` if `cst.kind` is not mapped
/// by this spec.
pub fn TreeExportSpec::export_flat_tree(
  self : TreeExportSpec,
  cst : CstNode,
  start? : Int32,
  end? : Int32,
) -> FlatTree raise TreeExportError {
  let out : Array[Int32] = []
  let meta = self.export_flat_tree_into(cst, out, start?, end?)
  let buffer = FixedArray::from_array(out)
  { top_id: meta.top_id, length: meta.length, buffer, }
}
