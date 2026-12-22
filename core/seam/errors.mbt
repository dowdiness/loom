///|
/// Error type for malformed `TreeBuilder` operations.
///
/// Raised by `TreeBuilder` when method calls violate structural or
/// metadata-policy invariants.
#derive(Debug, Eq)
pub(all) suberror TreeBuilderError {
  /// `finish_node` with no matching `start_node` (stack underflow)
  UnbalancedFinish
  /// Unclosed `start_node`(s) at `finish`
  UnbalancedStart(unclosed_nodes~ : Int32)
  /// Reused subtree was constructed under a different `SyntaxPolicy`
  ReusePolicyMismatch
}

///|
/// Error raised when CST construction or rewriting mixes incompatible
/// `SyntaxPolicy` domains.
#derive(Debug, Eq)
pub(all) suberror SyntaxPolicyError {
  /// A child or replacement node was constructed under a different `SyntaxPolicy`.
  PolicyMismatch
}

///|
pub impl Show for TreeBuilderError with fn output(self, logger) {
  match self {
    UnbalancedFinish =>
      logger.write_string(
        "TreeBuilderError: finish_node called without a matching start_node",
      )
    UnbalancedStart(unclosed_nodes~) =>
      logger.write_string(
        "TreeBuilderError: finish called with " +
        unclosed_nodes.to_string() +
        " unclosed node(s)",
      )
    ReusePolicyMismatch =>
      logger.write_string(
        "TreeBuilderError: reused node has a different SyntaxPolicy",
      )
  }
}

///|
pub impl Show for SyntaxPolicyError with fn output(self, logger) {
  match self {
    PolicyMismatch =>
      logger.write_string(
        "SyntaxPolicyError: mixed nodes from incompatible SyntaxPolicy domains",
      )
  }
}
