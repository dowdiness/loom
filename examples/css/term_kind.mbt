///|
/// Term kind enum for CSS parser example.
/// Consumed by loomgen via --term to generate SyntaxKind.
#loom.term
pub(all) enum TermKind {
  #loom.root
  Stylesheet
  #loom.node
  Rule
  #loom.node
  Decls
  #loom.node
  Decl
  #loom.errornode
  ErrorNode
}
