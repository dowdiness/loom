///|
/// Error type for malformed event streams.
///
/// Raised by `build_tree` and `EventBuffer::build_tree` when the event stream
/// violates structural, metadata-policy, or rebased-span invariants.
#derive(Debug, Eq)
pub(all) suberror EventStreamError {
  /// FinishNode with no matching StartNode (stack underflow)
  UnbalancedFinish
  /// Unclosed StartNode(s) at end of event stream
  UnbalancedStart(missing_finishes~ : Int32)
  /// Reused subtree was constructed under a different `CstMetadataPolicy`
  ReusePolicyMismatch
  /// Rebased reused subtree does not match the provided source span
  ReuseSpanMismatch
}

///|
pub extend EventStreamError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend EventStreamError with Eq::{not_equal, equal}
