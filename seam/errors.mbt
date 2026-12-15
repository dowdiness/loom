///|
/// Error type for malformed CST builder streams.
///
/// Raised by `TreeBuilder` when method calls violate structural or
/// metadata-policy invariants.
#derive(Debug, Eq)
pub(all) suberror EventStreamError {
  /// `finish_node` with no matching `start_node` (stack underflow)
  UnbalancedFinish
  /// Unclosed `start_node`(s) at `finish`
  UnbalancedStart(missing_finishes~ : Int32)
  /// Reused subtree was constructed under a different `CstMetadataPolicy`
  ReusePolicyMismatch
}

///|
pub extend EventStreamError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend EventStreamError with Eq::{not_equal, equal}
