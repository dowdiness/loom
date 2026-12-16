///|
fn[T] retain_direct_list_item_inline_children(
  children : Array[T],
  has_non_blank_content : (T) -> Bool,
) -> Array[T] {
  if children.iter().any(has_non_blank_content) {
    children
  } else {
    []
  }
}
