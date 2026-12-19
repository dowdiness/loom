///|
priv struct MojiTextDisplay {}

///|
fn diagnostic_display_units(
  text : String,
  start_column : Int32,
) -> Array[@moji.DisplayUnit] {
  try @moji.display_units(text, start_column~, tab_width=4) catch {
    _ => abort("diagnostic display-width context must be valid")
  } noraise {
    units => units
  }
}

///|
fn render_display_line(text : String, start_column : Int32) -> String {
  let builder = StringBuilder()
  diagnostic_display_units(text, start_column).each(unit => {
    let view = text.unsafe_view(start=unit.utf16_start(), end=unit.utf16_end())
    if view.equal_to_string("\t") {
      builder.write_string(" ".repeat(unit.cell_end() - unit.cell_start()))
    } else {
      builder.write_stringview(view)
    }
  })
  builder.to_string()
}

///|
fn marker_cells(
  text : String,
  start_column : Int32,
  utf16_start : Int32,
  utf16_end : Int32,
) -> (Int32, Int32) {
  let units = diagnostic_display_units(text, start_column)
  let line_cell_end = match units.last() {
    Some(unit) => unit.cell_end()
    None => start_column
  }
  let cell_start = match
    units.search_by(unit => utf16_start < unit.utf16_end()) {
    Some(index) => units[index].cell_start()
    None => line_cell_end + utf16_start - text.length()
  }
  let cell_end = match units.search_by(unit => utf16_end <= unit.utf16_end()) {
    Some(index) => {
      let unit = units[index]
      if utf16_end <= unit.utf16_start() {
        unit.cell_start()
      } else {
        unit.cell_end()
      }
    }
    None => line_cell_end + utf16_end - text.length()
  }
  (cell_start - start_column, cell_end - start_column)
}

///|
impl @diagnostic.TextDisplay for MojiTextDisplay with fn render_line(
  _,
  text,
  start_column,
) {
  render_display_line(text, start_column)
}

///|
impl @diagnostic.TextDisplay for MojiTextDisplay with fn marker_cells(
  _,
  text,
  start_column,
  utf16_start,
  utf16_end,
) {
  marker_cells(text, start_column, utf16_start, utf16_end)
}

///|
/// Grapheme-aware Unicode display capability for `@diagnostic.Diagnostic::render`
/// and `@diagnostic.render`.
pub fn text_display() -> &@diagnostic.TextDisplay {
  MojiTextDisplay::{ }
}
