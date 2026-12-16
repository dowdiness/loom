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
/// Sealed trait for span-bearing direct child elements (`SyntaxToken` and
/// `SyntaxNode`) validated through `ElementQuery`.
pub trait PositionedElement {
  fn element_kind() -> ProjectionShapeElement
  fn element_start(Self) -> Int32
  fn element_end(Self) -> Int32
}

///|
pub impl PositionedElement for SyntaxToken with fn element_kind() {
  TokenElement
}

///|
pub impl PositionedElement for SyntaxToken with fn element_start(self) {
  self.start()
}

///|
pub impl PositionedElement for SyntaxToken with fn element_end(self) {
  self.end()
}

///|
pub impl PositionedElement for SyntaxNode with fn element_kind() {
  ChildElement
}

///|
pub impl PositionedElement for SyntaxNode with fn element_start(self) {
  self.start()
}

///|
pub impl PositionedElement for SyntaxNode with fn element_end(self) {
  self.end()
}

///|
priv enum CardinalityScan[T] {
  Empty
  One(T)
  Many(count~ : Int32, start~ : Int32, end~ : Int32)
}

///|
fn[T : PositionedElement] CardinalityScan::push(
  self : CardinalityScan[T],
  item : T,
) -> CardinalityScan[T] {
  match self {
    Empty => One(item)
    One(first) =>
      Many(count=2, start=first.element_start(), end=item.element_end())
    Many(count~, start~, ..) =>
      Many(count=count + 1, start~, end=item.element_end())
  }
}

///|
/// Lazy one-shot direct-element query bound to a `SyntaxNode` or `ElementGroup`
/// scope, supporting cardinality validation without per-scope method
/// duplication. Each validator consumes the underlying iterator once.
struct ElementQuery[T] {
  node_kind : RawKind
  scope_start : Int32
  scope_end : Int32
  target_kind : RawKind
  iter : Iter[T]
}

///|
fn[T : PositionedElement] ElementQuery::shape_error(
  self : ElementQuery[T],
  expectation : ProjectionShapeExpectation,
  actual : Int32,
  span? : (Int32, Int32),
  message~ : String,
) -> ProjectionShapeError {
  let (start, end) = span.unwrap_or((self.scope_start, self.scope_end))
  ProjectionShapeError(
    message~,
    node_kind=self.node_kind,
    target_kind=self.target_kind,
    element=T::element_kind(),
    expectation~,
    actual~,
    start~,
    end~,
  )
}

///|
/// Require zero matched direct elements.
pub fn[T : PositionedElement] ElementQuery::expect_none(
  self : ElementQuery[T],
  message~ : String,
) -> Unit raise ProjectionShapeError {
  match self.iter.fold(init=Empty, CardinalityScan::push) {
    Empty => ()
    One(item) =>
      raise self.shape_error(
        ExpectedZero,
        1,
        span=(item.element_start(), item.element_end()),
        message~,
      )
    Many(count~, start~, end~) =>
      raise self.shape_error(ExpectedZero, count, span=(start, end), message~)
  }
}

///|
/// Accept zero or one matched direct element; reject two or more.
pub fn[T : PositionedElement] ElementQuery::optional(
  self : ElementQuery[T],
  message~ : String,
) -> T? raise ProjectionShapeError {
  match self.iter.fold(init=Empty, CardinalityScan::push) {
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
pub fn[T : PositionedElement] ElementQuery::required(
  self : ElementQuery[T],
  message~ : String,
) -> T raise ProjectionShapeError {
  match self.iter.fold(init=Empty, CardinalityScan::push) {
    One(item) => item
    Empty => raise self.shape_error(ExpectedOne, 0, message~)
    Many(count~, start~, end~) =>
      raise self.shape_error(ExpectedOne, count, span=(start, end), message~)
  }
}

///|
/// Require at least one matched direct element, preserving source order.
pub fn[T : PositionedElement] ElementQuery::required_many(
  self : ElementQuery[T],
  message~ : String,
) -> Array[T] raise ProjectionShapeError {
  let matches = self.iter.to_array()
  guard !matches.is_empty() else {
    raise self.shape_error(ExpectedAtLeastOne, 0, message~)
  }
  matches
}

///|
/// Query direct tokens of `kind` within this node for cardinality validation.
pub fn[K : ToRawKind] SyntaxNode::token_query(
  self : SyntaxNode,
  kind : K,
) -> ElementQuery[SyntaxToken] {
  let target_kind = kind.to_raw()
  {
    node_kind: self.kind(),
    scope_start: self.start(),
    scope_end: self.end(),
    target_kind,
    iter: self.tokens_of_kind(target_kind),
  }
}

///|
/// Query direct child nodes of `kind` within this node for cardinality validation.
pub fn[K : ToRawKind] SyntaxNode::child_query(
  self : SyntaxNode,
  kind : K,
) -> ElementQuery[SyntaxNode] {
  let target_kind = kind.to_raw()
  {
    node_kind: self.kind(),
    scope_start: self.start(),
    scope_end: self.end(),
    target_kind,
    iter: self.children_of_kind(target_kind),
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
