///|
fn block_start_facts(
  current : BlockTokenFact,
  after_prefix~ : BlockTokenFact = FactInline,
  current_indent~ : Int32 = 0,
  prefixed~ : Bool = false,
) -> BlockStartFacts {
  { current, after_prefix, current_indent, prefixed, }
}

///|
test "root block-start table" {
  assert_true(
    decide_root_block_start(block_start_facts(FactHeading))
    is StartHeading(false),
  )
  assert_true(
    decide_root_block_start(
      block_start_facts(
        FactIndentation,
        after_prefix=FactHeading,
        current_indent=3,
        prefixed=true,
      ),
    )
    is StartHeading(true),
  )
  assert_true(
    decide_root_block_start(
      block_start_facts(FactIndentation, current_indent=4, prefixed=true),
    )
    is StartIndentedCode,
  )
  assert_true(
    decide_root_block_start(
      block_start_facts(FactUnorderedMarker, current_indent=2),
    )
    is StartUnorderedList,
  )
  assert_true(
    decide_root_block_start(
      block_start_facts(FactUnorderedMarker, current_indent=4),
    )
    is StartIndentedCode,
  )
  assert_true(
    decide_root_block_start(
      block_start_facts(
        FactIndentation,
        after_prefix=FactFence,
        current_indent=3,
        prefixed=true,
      ),
    )
    is StartCodeFence(true),
  )
  assert_true(
    decide_root_block_start(
      block_start_facts(FactBlockQuoteMarker, current_indent=4),
    )
    is StartMarkerParagraph,
  )
  assert_true(
    decide_root_block_start(block_start_facts(FactHtmlBlock, current_indent=4))
    is StartOverIndentedHtmlParagraph,
  )
  assert_true(
    decide_root_block_start(block_start_facts(FactReferenceDefinition))
    is StartReferenceDefinition,
  )
}
