///|
/// Kind of direct child element being validated by projection shape queries.
#derive(Debug, Eq)
pub(all) enum ElementKind {
  Token
  Child
}

///|
/// Cardinality expected by a projection shape query.
#derive(Debug, Eq)
pub(all) enum Cardinality {
  Zero
  AtMostOne
  ExactlyOne
  AtLeastOne
}

///|
/// Structured error raised by `ElementQuery` cardinality validators.
///
/// `message` is supplied by the projection author so language-specific error
/// text stays at the projection layer. `start` and `end` identify the source
/// range to underline: the matched direct elements when present, or the scope's
/// whole range when the expected element is missing.
#derive(Debug, Eq)
pub(all) suberror CardinalityError {
  CardinalityError(
    message~ : String,
    node_kind~ : RawKind,
    target_kind~ : RawKind,
    element_kind~ : ElementKind,
    expected~ : Cardinality,
    actual~ : Int32,
    start~ : Int32,
    end~ : Int32,
  )
}

///|
pub impl Show for CardinalityError with fn output(self, logger) {
  let CardinalityError(message~, start~, end~, ..) = self
  logger.write_string(message)
  logger.write_string(" @[")
  logger.write_string(start.to_string())
  logger.write_string(",")
  logger.write_string(end.to_string())
  logger.write_string(")")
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
fn tokens_in_scope(
  scope : QueryScope,
  target_kind : RawKind,
) -> Iter[SyntaxToken] {
  match scope {
    NodeScope(node) => node.tokens_of(target_kind)
    GroupScope(group) =>
      group.elements
      .iter()
      .filter_map(element => {
        match element {
          SyntaxElement::Token(token) if token.kind() == target_kind =>
            Some(token)
          _ => None
        }
      })
  }
}

///|
fn children_in_scope(
  scope : QueryScope,
  target_kind : RawKind,
) -> Iter[SyntaxNode] {
  match scope {
    NodeScope(node) => node.children_of(target_kind)
    GroupScope(group) =>
      group.elements
      .iter()
      .filter_map(element => {
        match element {
          SyntaxElement::Node(node) if node.kind() == target_kind => Some(node)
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
  iter.fold(init=Empty, (state, item) => {
    match state {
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
#valtype
struct ElementQuery[T] {
  scope : QueryScope
  target_kind : RawKind
  element : ElementKind
  open_iter : (QueryScope, RawKind) -> Iter[T]
  span_of : (T) -> (Int32, Int32)
}

///|
/// Open a fresh iterator over all matched direct elements in source order.
pub fn[T] ElementQuery::iter(self : ElementQuery[T]) -> Iter[T] {
  (self.open_iter)(self.scope, self.target_kind)
}

///|
fn[T] ElementQuery::cardinality_error(
  self : ElementQuery[T],
  expected : Cardinality,
  actual : Int32,
  span? : (Int32, Int32),
  message~ : String,
) -> CardinalityError {
  let (start, end) = span.unwrap_or((self.scope.start(), self.scope.end()))
  CardinalityError(
    message~,
    node_kind=self.scope.node_kind(),
    target_kind=self.target_kind,
    element_kind=self.element,
    expected~,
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
) -> Unit raise CardinalityError {
  match CardinalityScan::scan(self.iter(), self.span_of) {
    Empty => ()
    One(item) =>
      raise self.cardinality_error(Zero, 1, span=(self.span_of)(item), message~)
    Many(count~, start~, end~) =>
      raise self.cardinality_error(Zero, count, span=(start, end), message~)
  }
}

///|
/// Accept zero or one matched direct element; reject two or more.
pub fn[T] ElementQuery::expect_optional(
  self : ElementQuery[T],
  message~ : String,
) -> T? raise CardinalityError {
  match CardinalityScan::scan(self.iter(), self.span_of) {
    Empty => None
    One(item) => Some(item)
    Many(count~, start~, end~) =>
      raise self.cardinality_error(
        AtMostOne,
        count,
        span=(start, end),
        message~,
      )
  }
}

///|
/// Require exactly one matched direct element.
pub fn[T] ElementQuery::expect_one(
  self : ElementQuery[T],
  message~ : String,
) -> T raise CardinalityError {
  match CardinalityScan::scan(self.iter(), self.span_of) {
    One(item) => item
    Empty => raise self.cardinality_error(ExactlyOne, 0, message~)
    Many(count~, start~, end~) =>
      raise self.cardinality_error(
        ExactlyOne,
        count,
        span=(start, end),
        message~,
      )
  }
}

///|
/// Require at least one matched direct element, preserving source order.
pub fn[T] ElementQuery::expect_many(
  self : ElementQuery[T],
  message~ : String,
) -> Array[T] raise CardinalityError {
  let matches = self.iter().to_array()
  guard !matches.is_empty() else {
    raise self.cardinality_error(AtLeastOne, 0, message~)
  }
  matches
}

///|
/// Query direct tokens of `kind` within this node for iteration or cardinality
/// validation.
pub fn[K : ToRawKind] SyntaxNode::query_tokens(
  self : SyntaxNode,
  kind : K,
) -> ElementQuery[SyntaxToken] {
  {
    scope: NodeScope(self),
    target_kind: kind.to_raw(),
    element: Token,
    open_iter: tokens_in_scope,
    span_of: token_span,
  }
}

///|
/// Query direct child nodes of `kind` within this node for iteration or
/// cardinality validation.
pub fn[K : ToRawKind] SyntaxNode::query_children(
  self : SyntaxNode,
  kind : K,
) -> ElementQuery[SyntaxNode] {
  {
    scope: NodeScope(self),
    target_kind: kind.to_raw(),
    element: Child,
    open_iter: children_in_scope,
    span_of: node_span,
  }
}
