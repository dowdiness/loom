///|
/// Kind of direct child element being validated by projection shape helpers.
#derive(Debug, Eq)
pub(all) enum ProjectionShapeElement {
  TokenElement
  ChildElement
}

///|
/// Cardinality expected by a projection shape helper.
#derive(Debug, Eq)
pub(all) enum ProjectionShapeExpectation {
  ExpectedZero
  ExpectedOptional
  ExpectedOne
  ExpectedAtLeastOne
}

///|
/// Structured error raised by projection shape helpers.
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
/// Internal direct-child query scope shared by `SyntaxNode` and `ElementGroup`.
priv trait ProjectionScope {
  fn scope_node_kind(Self) -> RawKind
  fn scope_span(Self) -> (Int32, Int32)
}

///|
/// Span-bearing direct child element (`SyntaxToken` or `SyntaxNode`) used by
/// generic cardinality validation without per-element-kind duplication.
priv trait PositionedElement {
  fn element_start(Self) -> Int32
  fn element_end(Self) -> Int32
}

///|
impl PositionedElement for SyntaxToken with fn element_start(self) {
  self.start()
}

///|
impl PositionedElement for SyntaxToken with fn element_end(self) {
  self.end()
}

///|
impl PositionedElement for SyntaxNode with fn element_start(self) {
  self.start()
}

///|
impl PositionedElement for SyntaxNode with fn element_end(self) {
  self.end()
}

///|
priv enum CardinalityScan[T] {
  Empty
  One(T)
  Many(count~ : Int32, start~ : Int32, end~ : Int32)
}

///|
/// Single-pass zero-allocation cardinality scan over a lazy iterator.
fn[T : PositionedElement] scan_cardinality(
  iter : Iter[T],
) -> CardinalityScan[T] {
  let mut first : T? = None
  let mut count = 0
  let mut first_start = 0
  let mut last_end = 0
  for item in iter {
    if count == 0 {
      first = Some(item)
      first_start = item.element_start()
    }
    last_end = item.element_end()
    count += 1
  }
  match first {
    None => Empty
    Some(item) if count == 1 => One(item)
    Some(_) => Many(count~, start=first_start, end=last_end)
  }
}

///|
fn[S : ProjectionScope] scope_shape_error(
  scope : S,
  target_kind : RawKind,
  element : ProjectionShapeElement,
  expectation : ProjectionShapeExpectation,
  actual : Int32,
  span? : (Int32, Int32),
  message~ : String,
) -> ProjectionShapeError {
  let (start, end) = span.unwrap_or_else(() => scope.scope_span())
  ProjectionShapeError(
    message~,
    node_kind=scope.scope_node_kind(),
    target_kind~,
    element~,
    expectation~,
    actual~,
    start~,
    end~,
  )
}

///|
fn[S : ProjectionScope, T : PositionedElement] scope_expect_none(
  scope : S,
  iter : Iter[T],
  kind : RawKind,
  element : ProjectionShapeElement,
  message~ : String,
) -> Unit raise ProjectionShapeError {
  match scan_cardinality(iter) {
    Empty => ()
    One(item) =>
      raise scope_shape_error(
        scope,
        kind,
        element,
        ExpectedZero,
        1,
        span=(item.element_start(), item.element_end()),
        message~,
      )
    Many(count~, start~, end~) =>
      raise scope_shape_error(
        scope,
        kind,
        element,
        ExpectedZero,
        count,
        span=(start, end),
        message~,
      )
  }
}

///|
fn[S : ProjectionScope, T : PositionedElement] scope_optional(
  scope : S,
  iter : Iter[T],
  kind : RawKind,
  element : ProjectionShapeElement,
  message~ : String,
) -> T? raise ProjectionShapeError {
  match scan_cardinality(iter) {
    Empty => None
    One(item) => Some(item)
    Many(count~, start~, end~) =>
      raise scope_shape_error(
        scope,
        kind,
        element,
        ExpectedOptional,
        count,
        span=(start, end),
        message~,
      )
  }
}

///|
fn[S : ProjectionScope, T : PositionedElement] scope_required(
  scope : S,
  iter : Iter[T],
  kind : RawKind,
  element : ProjectionShapeElement,
  message~ : String,
) -> T raise ProjectionShapeError {
  match scan_cardinality(iter) {
    One(item) => item
    Empty =>
      raise scope_shape_error(scope, kind, element, ExpectedOne, 0, message~)
    Many(count~, start~, end~) =>
      raise scope_shape_error(
        scope,
        kind,
        element,
        ExpectedOne,
        count,
        span=(start, end),
        message~,
      )
  }
}

///|
fn[S : ProjectionScope, T] scope_required_many(
  scope : S,
  iter : Iter[T],
  kind : RawKind,
  element : ProjectionShapeElement,
  message~ : String,
) -> Array[T] raise ProjectionShapeError {
  let matches = iter.to_array()
  if matches.length() > 0 {
    matches
  } else {
    raise scope_shape_error(
      scope,
      kind,
      element,
      ExpectedAtLeastOne,
      0,
      message~,
    )
  }
}

///|
impl ProjectionScope for SyntaxNode with fn scope_node_kind(self) {
  self.kind()
}

///|
impl ProjectionScope for SyntaxNode with fn scope_span(self) {
  (self.start(), self.end())
}

///|
/// Require zero direct tokens of `kind`.
pub fn[K : ToRawKind] SyntaxNode::expect_no_tokens_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> Unit raise ProjectionShapeError {
  let raw = kind.to_raw()
  scope_expect_none(self, self.tokens_of_kind(raw), raw, TokenElement, message~)
}

///|
/// Accept zero or one direct token of `kind`; reject two or more.
pub fn[K : ToRawKind] SyntaxNode::optional_token_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> SyntaxToken? raise ProjectionShapeError {
  let raw = kind.to_raw()
  scope_optional(self, self.tokens_of_kind(raw), raw, TokenElement, message~)
}

///|
/// Require exactly one direct token of `kind`.
pub fn[K : ToRawKind] SyntaxNode::required_token_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> SyntaxToken raise ProjectionShapeError {
  let raw = kind.to_raw()
  scope_required(self, self.tokens_of_kind(raw), raw, TokenElement, message~)
}

///|
/// Require at least one direct token of `kind`, preserving source order.
pub fn[K : ToRawKind] SyntaxNode::required_tokens_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> Array[SyntaxToken] raise ProjectionShapeError {
  let raw = kind.to_raw()
  scope_required_many(
    self,
    self.tokens_of_kind(raw),
    raw,
    TokenElement,
    message~,
  )
}

///|
/// Require zero direct child nodes of `kind`.
pub fn[K : ToRawKind] SyntaxNode::expect_no_children_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> Unit raise ProjectionShapeError {
  let raw = kind.to_raw()
  scope_expect_none(
    self,
    self.children_of_kind(raw),
    raw,
    ChildElement,
    message~,
  )
}

///|
/// Accept zero or one direct child node of `kind`; reject two or more.
pub fn[K : ToRawKind] SyntaxNode::optional_child_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> SyntaxNode? raise ProjectionShapeError {
  let raw = kind.to_raw()
  scope_optional(self, self.children_of_kind(raw), raw, ChildElement, message~)
}

///|
/// Require exactly one direct child node of `kind`.
pub fn[K : ToRawKind] SyntaxNode::required_child_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> SyntaxNode raise ProjectionShapeError {
  let raw = kind.to_raw()
  scope_required(self, self.children_of_kind(raw), raw, ChildElement, message~)
}

///|
/// Require at least one direct child node of `kind`, preserving source order.
pub fn[K : ToRawKind] SyntaxNode::required_children_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> Array[SyntaxNode] raise ProjectionShapeError {
  let raw = kind.to_raw()
  scope_required_many(
    self,
    self.children_of_kind(raw),
    raw,
    ChildElement,
    message~,
  )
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
