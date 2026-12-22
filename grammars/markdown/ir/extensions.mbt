///|
/// Semantic extensions enabled for one Markdown lowering pass.
///
/// Parsing remains lossless for extension-shaped syntax. These options decide
/// whether that syntax is promoted beyond CommonMark literal semantics.
#valtype
#derive(Eq, @debug.Debug)
pub struct Extensions {
  priv task_list : Bool
}

///|
/// CommonMark semantics without extensions.
pub fn Extensions::none() -> Extensions {
  { task_list: false, }
}

///|
/// CommonMark semantics with the GFM task-list-item extension.
pub fn Extensions::task_list() -> Extensions {
  { task_list: true, }
}

///|
fn Extensions::has_task_list(self : Extensions) -> Bool {
  self.task_list
}

///|
pub extend Extensions with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Extensions with Eq::{equal, not_equal}
