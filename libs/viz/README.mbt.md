# `dowdiness/loom_viz`

Language-agnostic Graphviz DOT renderer. Defines the `DotNode` trait; language
packages supply the implementation.

## Quick Start

```mbt check
///|
test "render DotTreeNode to DOT" {
  let tree : @loom_viz.DotTreeNode = {
    int_id: 0,
    id: "node0",
    label: "λx",
    attrs: {},
    children: [
      {
        int_id: 1,
        id: "node1",
        label: "x",
        attrs: {},
        children: [],
        edge_labels: [],
      },
    ],
    edge_labels: ["body"],
  }
  let dot = @loom_viz.to_dot(tree)
  assert_eq(dot.contains("node0 -> node1"), true)
  assert_eq(dot.contains("label=\"body\""), true)
}
```

## Public API

```mbt nocheck
pub(open) trait DotNode {
  fn node_id(Self) -> Int32
  fn label(Self) -> String
  fn node_attrs(Self) -> String
  fn children(Self) -> Array[Self]
  fn edge_label(Self, Int32) -> String
}

pub fn[T : DotNode] to_dot(T) -> String
```

## Method contracts

| Method | Returns | Notes |
|--------|---------|-------|
| `node_id` | Unique integer | Used as the DOT node name `node<id>` |
| `label` | Raw display text | The renderer DOT-escapes `"`, `\`, `\n` |
| `node_attrs` | Bare DOT attributes or `""` | e.g. `color="#c586c0", fillcolor="#c586c022"` — **no outer brackets** |
| `children` | Child nodes in order | `Array[Self]` keeps traversal monomorphic |
| `edge_label` | Role name or `""` | e.g. `"body"`, `"func"` — **no brackets** |

`node_attrs` and `edge_label` must return the **content inside** the DOT attribute
brackets, not the brackets themselves. The renderer owns the surrounding `[...]`.

## DOT output shape

```dot
digraph {
  bgcolor="transparent";
  node [shape=box, style="rounded,filled", fillcolor="#252526", ...];
  edge [fontname="Arial", fontcolor="#858585", ...];

  node0 [label="λx"] [color="#c586c0", ...];
  node0 -> node1 [label="body"];
  node1 [label="x"];
}
```

Default graph-wide style uses a dark theme. Per-node overrides via `node_attrs`
add a second attribute block on the same line, which is valid DOT.

## Implementing `DotNode` for a new language

MoonBit's orphan rule applies: you cannot implement a foreign trait for a foreign
type. Since `DotNode` is defined here and your AST type is defined elsewhere,
you need a local newtype wrapper:

```mbt nocheck
// In your language package

///|
priv struct MyDotNode {
  node : @ast.MyAstNode
}

///|
impl @loom_viz.DotNode for MyDotNode with fn node_id(self) {
  self.node.id
}

///|
impl @loom_viz.DotNode for MyDotNode with fn label(self) {
  ...
}

///|
impl @loom_viz.DotNode for MyDotNode with fn node_attrs(self) {
  ...
}

///|
impl @loom_viz.DotNode for MyDotNode with fn children(self) {
  self.node.children.map(fn(c) { { node: c, } })
}

///|
impl @loom_viz.DotNode for MyDotNode with fn edge_label(self, i) {
  ...
}

///|
pub fn to_dot(node : @ast.MyAstNode) -> String {
  @loom_viz.to_dot({ node, })
}
```

See [`grammars/lambda/dot_node.mbt`](../../grammars/lambda/dot_node.mbt) for the reference implementation.
