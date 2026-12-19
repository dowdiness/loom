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
  UnbalancedStart(missing_finishes~ : Int32)
  /// Reused subtree was constructed under a different `CstMetadataPolicy`
  ReusePolicyMismatch
}

///|
/// Error raised when CST construction or rewriting mixes incompatible
/// `CstMetadataPolicy` domains.
#derive(Debug, Eq)
pub(all) suberror CstMetadataError {
  /// A child or replacement node was constructed under a different `CstMetadataPolicy`.
  PolicyMismatch
}
