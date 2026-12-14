///|
/// Emit `views.g.mbt` — typed per-target projection accessor structs for each
/// `#loom.view` annotation in a `#loom.term` enum.
///
/// For each target node with one or more `#loom.view` edges, generates:
///   - An unboxed `*Proj(@seam.SyntaxNode)` tuple struct
///   - A `cast` function to narrow a SyntaxNode to that projection
///   - `@seam.AstView` impl + `pub extend` for dot-method `syntax_node()`
///   - Named accessor methods that wrap projection_shape helpers

///|
/// Generate view accessor content for a `#loom.term` enum.
/// Returns the file content (or empty string when there are no View variants).
fn emit_view_accessors(
  term_enum : EnumDecl,
  syntax_type_name : String,
) -> String {
  let view_groups : Map[String, Array[(String, String, ViewCardinality)]] = Map([],
  )
  for v in term_enum.variants {
    match v.role {
      View(target, property, cardinality) => {
        let entry = (v.name, property, cardinality)
        match view_groups.get(target) {
          Some(arr) => arr.push(entry)
          None => view_groups.set(target, [entry])
        }
      }
      _ => ()
    }
  }

  if view_groups.length() == 0 {
    return ""
  }

  let b = StringBuilder()
  b.write_string("///|\n")
  b.write_string(
    "/// Generated typed projection accessors from #loom.view annotations.\n",
  )

  let sorted_targets = view_groups.keys().to_array()
  sorted_targets.sort()

  for target in sorted_targets {
    let edges = view_groups.get(target).unwrap()
    edges.sort_by((a, b) => a.1.compare(b.1))
    let view_struct_name = target + "Proj"

    b.write_string("\n///|\n")
    b.write_string("pub struct ")
    b.write_string(view_struct_name)
    b.write_string("(@seam.SyntaxNode)\n")

    b.write_string("\n///|\n")
    b.write_string("pub fn ")
    b.write_string(view_struct_name)
    b.write_string("::cast(n : @seam.SyntaxNode) -> ")
    b.write_string(view_struct_name)
    b.write_string("? {\n")
    b.write_string("  if ")
    b.write_string(syntax_type_name)
    b.write_string("::from_raw(n.kind()) == ")
    b.write_string(target)
    b.write_string(" {\n")
    b.write_string("    Some(")
    b.write_string(view_struct_name)
    b.write_string("(n))\n")
    b.write_string("  } else {\n    None\n  }\n}\n")

    b.write_string("\n///|\n")
    b.write_string("pub impl @seam.AstView for ")
    b.write_string(view_struct_name)
    b.write_string(" with syntax_node(self) {\n  self.0\n}\n")

    b.write_string("\n///|\n")
    b.write_string("pub extend ")
    b.write_string(view_struct_name)
    b.write_string(" with @dowdiness/seam.AstView::{syntax_node}\n")

    for edge in edges {
      let (variant_name, property_name, cardinality) = edge
      let (helper_name, raw_return_type) = match cardinality {
        ViewOne => ("required_child_of_kind", "@seam.SyntaxNode")
        ViewOptional => ("optional_child_of_kind", "@seam.SyntaxNode?")
        ViewZeroOrMore => ("children_of_kind", "Array[@seam.SyntaxNode]")
        ViewOneOrMore =>
          ("required_children_of_kind", "Array[@seam.SyntaxNode]")
      }
      b.write_string("\n///|\n")
      b.write_string("pub fn ")
      b.write_string(view_struct_name)
      b.write_string("::")
      b.write_string(property_name)
      if cardinality is ViewZeroOrMore {
        b.write_string("(self : ")
        b.write_string(view_struct_name)
        b.write_string(") -> ")
        b.write_string(raw_return_type)
        b.write_string(" {\n")
        b.write_string("  self.0.")
        b.write_string(helper_name)
        b.write_string("(")
        b.write_string(variant_name)
        b.write_string(").to_array()\n")
        b.write_string("}\n")
      } else {
        let cardinality_desc = match cardinality {
          ViewOne => "exactly one " + variant_name
          ViewOptional => "at most one " + variant_name
          ViewOneOrMore => "at least one " + variant_name
          ViewZeroOrMore => ""
        }
        let default_message = "\"view " +
          target +
          "." +
          property_name +
          " expects " +
          cardinality_desc +
          "\""
        b.write_string("(\n  self : ")
        b.write_string(view_struct_name)
        b.write_string(",\n  message~ : String = ")
        b.write_string(default_message)
        b.write_string(",\n) -> ")
        b.write_string(raw_return_type)
        b.write_string(" raise @seam.ProjectionShapeError {\n")
        b.write_string("  self.0.")
        b.write_string(helper_name)
        b.write_string("(")
        b.write_string(variant_name)
        b.write_string(", message~)\n")
        b.write_string("}\n")
      }
    }
  }

  b.to_string()
}
