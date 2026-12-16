///|
/// Kind of direct child element being validated by projection shape queries.
#derive(Debug, Eq)
pub(all) enum ProjectionShapeElement {
  TokenElement
  ChildElement
}

///|
/// Cardinality expected by a projection shape query.
#derive(Debug, Eq)
pub(all) enum ProjectionShapeExpectation {
  ExpectedZero
  ExpectedOptional
  ExpectedOne
  ExpectedAtLeastOne
}

///|
/// Structured error raised by `ElementQuery` cardinality validators.
///
/// `message` is supplied by the projection author so language-specific error
/// text stays at the projection layer. `start` and `end` identify the source
/// range to underline: the matched direct elements when present, or the scope's
/// whole range when the expected element is missing.
#derive(Debug, Eq)
pub(all) suberror ProjectionShapeError {
  ProjectionShapeError(
    message~ : String,
    node_kind~ : RawKind,
    target_kind~ : RawKind,
    element~ : ProjectionShapeElement,
    expectation~ : ProjectionShapeExpectation,
    actual~ : Int32,
    start~ : Int32,
    end~ : Int32,
  )
}

///|
priv enum QueryScope {
  NodeScope(SyntaxNode)
  GroupScope(ElementGroup)
}

///|
fn QueryScope::node_kind(self : QueryScope) -> RawKind {
  match self {
    NodeScope(node) => node.kind()
    GroupScope(group) => group.node_kind
  }
}

///|
fn QueryScope::start(self : QueryScope) -> Int32 {
  match self {
    NodeScope(node) => node.start()
    GroupScope(group) => group.start
  }
}

///|
fn QueryScope::end(self : QueryScope) -> Int32 {
  match self {
    NodeScope(node) => node.end()
    GroupScope(group) => group.end
  }
}

///|
fn open_token_iter(
  scope : QueryScope,
  target_kind : RawKind,
) -> Iter[SyntaxToken] {
  match scope {
    NodeScope(node) => node.tokens_of_kind(target_kind)
    GroupScope(group) =>
      group.elements
      .iter()
      .filter_map(elem => {
        match elem {
          SyntaxElement::Token(t) if t.kind() == target_kind => Some(t)
          _ => None
        }
      })
  }
}

///|
fn open_node_iter(
  scope : QueryScope,
  target_kind : RawKind,
) -> Iter[SyntaxNode] {
  match scope {
    NodeScope(node) => node.children_of_kind(target_kind)
    GroupScope(group) =>
      group.elements
      .iter()
      .filter_map(elem => {
        match elem {
          SyntaxElement::Node(n) if n.kind() == target_kind => Some(n)
          _ => None
        }
      })
  }
}

///|
fn token_span(token : SyntaxToken) -> (Int32, Int32) {
  (token.start(), token.end())
}

///|
fn node_span(node : SyntaxNode) -> (Int32, Int32) {
  (node.start(), node.end())
}

///|
priv enum CardinalityScan[T] {
  Empty
  One(T)
  Many(count~ : Int32, start~ : Int32, end~ : Int32)
}

///|
fn[T] CardinalityScan::scan(
  iter : Iter[T],
  span_of : (T) -> (Int32, Int32),
) -> CardinalityScan[T] {
  iter.fold(init=Empty, (acc, item) => {
    match acc {
      Empty => One(item)
      One(first) => {
        let (first_start, _) = span_of(first)
        let (_, item_end) = span_of(item)
        Many(count=2, start=first_start, end=item_end)
      }
      Many(count~, start~, ..) => {
        let (_, item_end) = span_of(item)
        Many(count=count + 1, start~, end=item_end)
      }
    }
  })
}

///|
/// Reusable lazy direct-element query bound to a `SyntaxNode` or `ElementGroup`
/// scope, supporting iteration and cardinality validation without per-scope
/// method duplication.
struct ElementQuery[T] {
  scope : QueryScope
  target_kind : RawKind
  element : ProjectionShapeElement
  open_iter : (QueryScope, RawKind) -> Iter[T]
  span_of : (T) -> (Int32, Int32)
}

///|
/// Open a fresh iterator over all matched direct elements in source order.
pub fn[T] ElementQuery::iter(self : ElementQuery[T]) -> Iter[T] {
  (self.open_iter)(self.scope, self.target_kind)
}

///|
/// Return the first matched direct element, if any.
pub fn[T] ElementQuery::first(self : ElementQuery[T]) -> T? {
  self.iter().next()
}

///|
/// True when no direct element matches this query.
pub fn[T] ElementQuery::is_empty(self : ElementQuery[T]) -> Bool {
  self.first() is None
}

///|
/// Number of matched direct elements.
pub fn[T] ElementQuery::count(self : ElementQuery[T]) -> Int32 {
  self.iter().count()
}

///|
/// Collect all matched direct elements in source order.
pub fn[T] ElementQuery::to_array(self : ElementQuery[T]) -> Array[T] {
  self.iter().to_array()
}

///|
fn[T] ElementQuery::shape_error(
  self : ElementQuery[T],
  expectation : ProjectionShapeExpectation,
  actual : Int32,
  span? : (Int32, Int32),
  message~ : String,
) -> ProjectionShapeError {
  let (start, end) = span.unwrap_or((self.scope.start(), self.scope.end()))
  ProjectionShapeError(
    message~,
    node_kind=self.scope.node_kind(),
    target_kind=self.target_kind,
    element=self.element,
    expectation~,
    actual~,
    start~,
    end~,
  )
}

///|
/// Require zero matched direct elements.
pub fn[T] ElementQuery::expect_none(
  self : ElementQuery[T],
  message~ : String,
) -> Unit raise ProjectionShapeError {
  match CardinalityScan::scan(self.iter(), self.span_of) {
    Empty => ()
    One(item) =>
      raise self.shape_error(
        ExpectedZero,
        1,
        span=(self.span_of)(item),
        message~,
      )
    Many(count~, start~, end~) =>
      raise self.shape_error(ExpectedZero, count, span=(start, end), message~)
  }
}

///|
/// Accept zero or one matched direct element; reject two or more.
pub fn[T] ElementQuery::optional(
  self : ElementQuery[T],
  message~ : String,
) -> T? raise ProjectionShapeError {
  match CardinalityScan::scan(self.iter(), self.span_of) {
    Empty => None
    One(item) => Some(item)
    Many(count~, start~, end~) =>
      raise self.shape_error(
        ExpectedOptional,
        count,
        span=(start, end),
        message~,
      )
  }
}

///|
/// Require exactly one matched direct element.
pub fn[T] ElementQuery::required(
  self : ElementQuery[T],
  message~ : String,
) -> T raise ProjectionShapeError {
  match CardinalityScan::scan(self.iter(), self.span_of) {
    One(item) => item
    Empty => raise self.shape_error(ExpectedOne, 0, message~)
    Many(count~, start~, end~) =>
      raise self.shape_error(ExpectedOne, count, span=(start, end), message~)
  }
}

///|
/// Require at least one matched direct element, preserving source order.
pub fn[T] ElementQuery::required_many(
  self : ElementQuery[T],
  message~ : String,
) -> Array[T] raise ProjectionShapeError {
  let matches = self.to_array()
  guard !matches.is_empty() else {
    raise self.shape_error(ExpectedAtLeastOne, 0, message~)
  }
  matches
}

///|
/// Query direct tokens of `kind` within this node for iteration or cardinality
/// validation.
pub fn[K : ToRawKind] SyntaxNode::token_query(
  self : SyntaxNode,
  kind : K,
) -> ElementQuery[SyntaxToken] {
  {
    scope: NodeScope(self),
    target_kind: kind.to_raw(),
    element: TokenElement,
    open_iter: open_token_iter,
    span_of: token_span,
  }
}

///|
/// Query direct child nodes of `kind` within this node for iteration or
/// cardinality validation.
pub fn[K : ToRawKind] SyntaxNode::child_query(
  self : SyntaxNode,
  kind : K,
) -> ElementQuery[SyntaxNode] {
  {
    scope: NodeScope(self),
    target_kind: kind.to_raw(),
    element: ChildElement,
    open_iter: open_node_iter,
    span_of: node_span,
  }
}

///|
pub extend ProjectionShapeElement with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ProjectionShapeElement with Eq::{not_equal, equal}

///|
pub extend ProjectionShapeExpectation with @moonbitlang/core/debug.Debug::{
  to_repr,
}

///|
pub extend ProjectionShapeExpectation with Eq::{not_equal, equal}

///|
pub extend ProjectionShapeError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ProjectionShapeError with Eq::{not_equal, equal}
