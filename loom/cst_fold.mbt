///|
/// Memoization statistics for the most recent `CstFold::fold` call.
#derive(Eq, @debug.Debug)
pub struct FoldStats {
  reused : Int32
  recomputed : Int32
}

///|
/// Rebuild the cache often enough to bound stale edit-generation retention,
/// while amortizing the O(current tree) reachability walk across folds.
let cst_fold_compaction_interval : Int32 = 64

///|
/// Memoizing CST-to-AST fold keyed by offset-independent green `CstNode`.
///
/// Ownership contract: `CstFold` caches and returns `Ast` values by reference
/// on equal-CST subtree hits. `Ast` must be externally immutable, using
/// `ReadOnlyArray[T]` for any exposed sequence payload or accessor; mutating a
/// returned `Ast` in place corrupts cached subtrees.
pub struct CstFold[Ast] {
  priv algebra : (@seam.CstNode, (@seam.CstNode) -> Ast) -> Ast
  priv mut cache : @hashmap.HashMap[@seam.CstNode, Ast]
  priv mut folds_since_compaction : Int32
  priv mut last_stats : FoldStats
}

///|
pub fn[Ast] CstFold::CstFold(
  algebra : (@seam.CstNode, (@seam.CstNode) -> Ast) -> Ast,
) -> CstFold[Ast] {
  {
    algebra,
    cache: @hashmap.HashMap([]),
    folds_since_compaction: 0,
    last_stats: { reused: 0, recomputed: 0, },
  }
}

///|
/// Retain only cache entries structurally reachable from `root`, refreshing
/// keys so unchanged subtrees do not pin older backing source strings.
fn[Ast] CstFold::compact_reachable(
  self : CstFold[Ast],
  root : @seam.CstNode,
) -> Unit {
  let retained : @hashmap.HashMap[@seam.CstNode, Ast] = @hashmap.HashMap([])
  for element in @seam.CstElement::Node(root).iter() {
    match element {
      @seam.CstElement::Node(cst) =>
        match self.cache.get(cst) {
          Some(result) => retained.set(cst, result)
          None => ()
        }
      @seam.CstElement::Token(_) => ()
    }
  }
  self.cache = retained
}

///|
pub fn[Ast] CstFold::fold(self : CstFold[Ast], node : @seam.CstNode) -> Ast {
  let mut reused = 0
  let mut recomputed = 0
  fn visit(n : @seam.CstNode) -> Ast {
    match self.cache.get(n) {
      Some(v) => {
        reused += 1
        v
      }
      None => {
        recomputed += 1
        let v = (self.algebra)(n, visit)
        self.cache.set(n, v)
        v
      }
    }
  }
  let result = visit(node)
  self.last_stats = { reused, recomputed, }
  self.folds_since_compaction += 1
  if self.folds_since_compaction >= cst_fold_compaction_interval {
    self.compact_reachable(node)
    self.folds_since_compaction = 0
  }
  result
}

///|
pub fn[Ast] CstFold::stats(self : CstFold[Ast]) -> FoldStats {
  self.last_stats
}
