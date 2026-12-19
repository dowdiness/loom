///|
test "NodeInterner: intern returns structurally equal node" {
  let ni = NodeInterner()
  let node = CstNode(RawKind(1), [])
  let result = ni.intern(node)
  inspect(result == node, content="true")
}

///|
test "NodeInterner: second call for equal structure does not grow size" {
  let ni = NodeInterner()
  let _ = ni.intern(CstNode(RawKind(1), []))
  let _ = ni.intern(CstNode(RawKind(1), [])) // structurally equal
  inspect(ni.size(), content="1")
}

///|
test "NodeInterner: distinct structures get distinct entries" {
  let ni = NodeInterner()
  let _ = ni.intern(CstNode(RawKind(1), []))
  let _ = ni.intern(CstNode(RawKind(2), []))
  inspect(ni.size(), content="2")
}

///|
test "NodeInterner: clear resets size to zero" {
  let ni = NodeInterner()
  let _ = ni.intern(CstNode(RawKind(1), []))
  inspect(ni.size(), content="1")
  ni.clear()
  inspect(ni.size(), content="0")
}

///|
test "NodeInterner: intern works correctly after clear" {
  let ni = NodeInterner()
  let _ = ni.intern(CstNode(RawKind(1), []))
  ni.clear()
  let _ = ni.intern(CstNode(RawKind(1), []))
  inspect(ni.size(), content="1")
}

///|
test "NodeInterner: parent with interned children deduplicates" {
  let ni = NodeInterner()
  let child = ni.intern(CstNode(RawKind(1), []))
  let p1 = CstNode(RawKind(2), [Node(child)])
  let p2 = CstNode(RawKind(2), [Node(child)])
  let _ = ni.intern(p1)
  let _ = ni.intern(p2)
  inspect(ni.size(), content="2") // child + parent, no duplicate parent
}

///|
test "NodeInterner: nodes differing only in contains_error are distinct" {
  let ni = NodeInterner()
  // Same structure, different contains_error (built with vs without error_kind)
  let healthy = CstNode(RawKind(1), [])
  let error_policy = SyntaxPolicy(error_kind=RawKind(1))
  let error_bearing = CstNode(RawKind(1), [], policy=error_policy)
  inspect(healthy.contains_error, content="false")
  inspect(error_bearing.contains_error, content="true")
  let interned_healthy = ni.intern(healthy)
  let interned_error = ni.intern(error_bearing)
  // They must be interned as distinct entries
  inspect(ni.size(), content="2")
  inspect(physical_equal(interned_healthy, interned_error), content="false")
}
