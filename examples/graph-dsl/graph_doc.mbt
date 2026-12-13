///|
#derive(Eq, Debug)
pub struct SourceSpan {
  priv start : Int32
  priv end : Int32
}

///|
fn SourceSpan::SourceSpan(start~ : Int32, end~ : Int32) -> SourceSpan {
  { start, end, }
}

///|
pub fn SourceSpan::start(self : SourceSpan) -> Int32 {
  self.start
}

///|
pub fn SourceSpan::end(self : SourceSpan) -> Int32 {
  self.end
}

///|
pub fn SourceSpan::length(self : SourceSpan) -> Int32 {
  self.end - self.start
}

///|
#derive(Eq, Debug)
pub(all) enum GraphTokenRole {
  NodeBindingName
  ConstructorName
  ParameterName
  InputReference
  OutputMarker
  OutputName
  NumericParameter
  Unit
  StringField
  EnumField
}

///|
pub impl Show for GraphTokenRole with fn output(self, logger) {
  logger.write_string(
    match self {
      NodeBindingName => "NodeBindingName"
      ConstructorName => "ConstructorName"
      ParameterName => "ParameterName"
      InputReference => "InputReference"
      OutputMarker => "OutputMarker"
      OutputName => "OutputName"
      NumericParameter => "NumericParameter"
      Unit => "Unit"
      StringField => "StringField"
      EnumField => "EnumField"
    },
  )
}

///|
#derive(Eq, Debug)
pub enum GraphValueKind {
  Numeric
  StringValue
  EnumValue
  InputRef
}

///|
pub impl Show for GraphValueKind with fn output(self, logger) {
  logger.write_string(
    match self {
      Numeric => "Numeric"
      StringValue => "StringValue"
      EnumValue => "EnumValue"
      InputRef => "InputRef"
    },
  )
}

///|
#derive(Eq, Debug)
pub struct GraphToken {
  priv role : GraphTokenRole
  priv text : String
  priv start : Int32
  priv end : Int32
}

///|
fn GraphToken::GraphToken(
  role~ : GraphTokenRole,
  text~ : String,
  start~ : Int32,
  end~ : Int32,
) -> GraphToken {
  { role, text, start, end, }
}

///|
pub fn GraphToken::role(self : GraphToken) -> GraphTokenRole {
  self.role
}

///|
pub fn GraphToken::text(self : GraphToken) -> String {
  self.text
}

///|
pub fn GraphToken::start(self : GraphToken) -> Int32 {
  self.start
}

///|
pub fn GraphToken::end(self : GraphToken) -> Int32 {
  self.end
}

///|
pub fn GraphToken::span(self : GraphToken) -> SourceSpan {
  SourceSpan(start=self.start, end=self.end)
}

///|
#derive(Eq, Debug)
pub struct GraphParam {
  priv name : String
  priv name_token : GraphToken
  priv value_kind : GraphValueKind
  priv value_tokens : ReadOnlyArray[GraphToken]
}

///|
fn GraphParam::GraphParam(
  name~ : String,
  name_token~ : GraphToken,
  value_kind~ : GraphValueKind,
  value_tokens~ : Array[GraphToken],
) -> GraphParam {
  {
    name,
    name_token,
    value_kind,
    value_tokens: ReadOnlyArray::from_array(value_tokens),
  }
}

///|
pub fn GraphParam::name(self : GraphParam) -> String {
  self.name
}

///|
pub fn GraphParam::name_token(self : GraphParam) -> GraphToken {
  self.name_token
}

///|
pub fn GraphParam::value_kind(self : GraphParam) -> GraphValueKind {
  self.value_kind
}

///|
pub fn GraphParam::value_tokens(self : GraphParam) -> ReadOnlyArray[GraphToken] {
  self.value_tokens
}

///|
#derive(Eq, Debug)
pub struct GraphNode {
  priv id : String
  priv binding : String
  priv binding_token : GraphToken
  priv constructor_name : String
  priv constructor_token : GraphToken
  priv params : ReadOnlyArray[GraphParam]
  priv output_tokens : ReadOnlyArray[GraphToken]
  priv start : Int32
  priv end : Int32
  priv argument_insert_offset : Int32
  priv connection_separator : Bool
}

///|
fn GraphNode::GraphNode(
  id~ : String,
  binding~ : String,
  binding_token~ : GraphToken,
  constructor_name~ : String,
  constructor_token~ : GraphToken,
  params~ : Array[GraphParam],
  output_tokens~ : Array[GraphToken],
  start~ : Int32,
  end~ : Int32,
  argument_insert_offset~ : Int32,
  connection_separator~ : Bool,
) -> GraphNode {
  {
    id,
    binding,
    binding_token,
    constructor_name,
    constructor_token,
    params: ReadOnlyArray::from_array(params),
    output_tokens: ReadOnlyArray::from_array(output_tokens),
    start,
    end,
    argument_insert_offset,
    connection_separator,
  }
}

///|
pub fn GraphNode::id(self : GraphNode) -> String {
  self.id
}

///|
pub fn GraphNode::binding(self : GraphNode) -> String {
  self.binding
}

///|
pub fn GraphNode::binding_token(self : GraphNode) -> GraphToken {
  self.binding_token
}

///|
pub fn GraphNode::constructor_name(self : GraphNode) -> String {
  self.constructor_name
}

///|
pub fn GraphNode::constructor_token(self : GraphNode) -> GraphToken {
  self.constructor_token
}

///|
pub fn GraphNode::params(self : GraphNode) -> ReadOnlyArray[GraphParam] {
  self.params
}

///|
pub fn GraphNode::output_tokens(self : GraphNode) -> ReadOnlyArray[GraphToken] {
  self.output_tokens
}

///|
pub fn GraphNode::start(self : GraphNode) -> Int32 {
  self.start
}

///|
pub fn GraphNode::end(self : GraphNode) -> Int32 {
  self.end
}

///|
#derive(Eq, Debug)
pub struct GraphDoc {
  priv source : String
  priv nodes : ReadOnlyArray[GraphNode]
  priv tokens : ReadOnlyArray[GraphToken]
}

///|
fn GraphDoc::GraphDoc(
  source~ : String,
  nodes~ : Array[GraphNode],
  tokens~ : Array[GraphToken],
) -> GraphDoc {
  {
    source,
    nodes: ReadOnlyArray::from_array(nodes),
    tokens: ReadOnlyArray::from_array(tokens),
  }
}

///|
pub fn GraphDoc::source(self : GraphDoc) -> String {
  self.source
}

///|
pub fn GraphDoc::nodes(self : GraphDoc) -> ReadOnlyArray[GraphNode] {
  self.nodes
}

///|
pub fn GraphDoc::tokens(self : GraphDoc) -> ReadOnlyArray[GraphToken] {
  self.tokens
}

///|
pub fn GraphDoc::tokens_for_role(
  self : GraphDoc,
  role : GraphTokenRole,
) -> Array[GraphToken] {
  let result : Array[GraphToken] = []
  for token in self.tokens {
    if token.role == role {
      result.push(token)
    }
  }
  result
}

///|
pub fn GraphDoc::find_node(self : GraphDoc, binding : String) -> GraphNode? {
  for node in self.nodes {
    if node.binding == binding {
      return Some(node)
    }
  }
  None
}

///|
/// Look up a node by its projection-identity token (`GraphNode::id()`), the
/// stable cross-frame identity assigned by `ProjectionIdentityTracker`. Mirrors
/// `find_node`, which keys on the (rename-mutable) binding name.
pub fn GraphDoc::find_node_by_id(self : GraphDoc, id : String) -> GraphNode? {
  for node in self.nodes {
    if node.id == id {
      return Some(node)
    }
  }
  None
}

///|
pub extend GraphDoc with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphDoc with Eq::{equal, not_equal}

///|
pub extend GraphNode with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphNode with Eq::{equal, not_equal}

///|
pub extend GraphParam with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphParam with Eq::{equal, not_equal}

///|
pub extend GraphToken with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphToken with Eq::{equal, not_equal}

///|
pub extend GraphTokenRole with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphTokenRole with Eq::{equal, not_equal}

///|
pub extend GraphTokenRole with Show::{output, to_string}

///|
pub extend GraphValueKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphValueKind with Eq::{equal, not_equal}

///|
pub extend GraphValueKind with Show::{output, to_string}

///|
pub extend SourceSpan with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend SourceSpan with Eq::{equal, not_equal}
