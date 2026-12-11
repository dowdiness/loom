/// Memoization statistics for the most recent `CstFold::fold` call.
#derive(@debug.Debug)
pub struct FoldStats {
  reused : Int
  recomputed : Int
  unvisited : Int
}

/// Memoizing CST-to-AST fold keyed by green `CstNode`.
pub struct CstFold[Ast] {
  priv algebra : (@seam.SyntaxNode, (@seam.SyntaxNode) -> Ast) -> Ast
  priv mut cache : @hashmap.HashMap[@seam.CstNode, Ast]
  priv mut last_stats : FoldStats
}

pub fn[Ast] CstFold::CstFold(
  algebra : (@seam.SyntaxNode, (@seam.SyntaxNode) -> Ast) -> Ast,
) -> CstFold[Ast] {
  {
    algebra,
    cache: @hashmap.HashMap([]),
    last_stats: { reused: 0, recomputed: 0, unvisited: 0 },
  }
}

pub fn[Ast] CstFold::fold(
  self : CstFold[Ast],
  node : @seam.SyntaxNode,
) -> Ast {
  let prev_size = self.cache.length()
  let next_cache : @hashmap.HashMap[@seam.CstNode, Ast] = @hashmap.HashMap([])
  let mut reused = 0
  let mut recomputed = 0
  fn visit(n : @seam.SyntaxNode) -> Ast {
    let green = n.cst_node()
    match next_cache.get(green) {
      Some(v) => v
      None =>
        match self.cache.get(green) {
          Some(v) => {
            reused += 1
            next_cache.set(green, v)
            v
          }
          None => {
            recomputed += 1
            let v = (self.algebra)(n, visit)
            next_cache.set(green, v)
            v
          }
        }
    }
  }
  let result = visit(node)
  let unvisited = if prev_size > reused { prev_size - reused } else { 0 }
  self.cache = next_cache
  self.last_stats = { reused, recomputed, unvisited }
  result
}

pub fn[Ast] CstFold::stats(self : CstFold[Ast]) -> FoldStats {
  self.last_stats
}
