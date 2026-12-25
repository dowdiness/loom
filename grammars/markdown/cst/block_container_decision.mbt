///|
/// @token.Token-level facts are deliberately smaller than Markdown tokens. The shell
/// classifies without consuming; the core never reads ParserContext.
priv enum BlockTokenFact {
  FactThematicBreak
  FactHeading
  FactUnorderedMarker
  FactOrderedMarker
  FactBlockQuoteMarker
  FactFence
  FactHtmlBlock
  FactReferenceDefinition
  FactBlank
  FactIndentation
  FactNewline
  FactEnd
  FactInline
}

///|
priv struct BlockStartFacts {
  current : BlockTokenFact
  after_prefix : BlockTokenFact
  current_indent : Int32
  prefixed : Bool
}

///|
/// Typed shell actions preserve the current parser dispatch exactly.
priv enum BlockStartAction {
  StartThematicBreak(Bool)
  StartHeading(Bool)
  StartUnorderedList
  StartOrderedList
  StartBlockQuote
  StartCodeFence(Bool)
  StartHtmlBlock(Bool)
  StartReferenceDefinition
  StartIndentedCode
  StartParagraph
  StartMarkerParagraph
  StartOverIndentedHtmlParagraph
  ConsumeBlankLine
  ConsumeNewline
  EndOfInput
}

///|
fn decide_root_block_start(facts : BlockStartFacts) -> BlockStartAction {
  match facts.current {
    FactThematicBreak => StartThematicBreak(facts.prefixed)
    FactHeading => StartHeading(facts.prefixed)
    FactUnorderedMarker =>
      if facts.current_indent >= 0 && facts.current_indent <= 3 {
        StartUnorderedList
      } else if facts.current_indent >= 4 {
        StartIndentedCode
      } else {
        StartMarkerParagraph
      }
    FactOrderedMarker =>
      if facts.current_indent >= 0 && facts.current_indent <= 3 {
        StartOrderedList
      } else if facts.current_indent >= 4 {
        StartIndentedCode
      } else {
        StartMarkerParagraph
      }
    FactBlockQuoteMarker =>
      if facts.current_indent <= 3 {
        StartBlockQuote
      } else {
        StartMarkerParagraph
      }
    FactFence => StartCodeFence(facts.prefixed)
    FactHtmlBlock =>
      if facts.current_indent <= 3 {
        StartHtmlBlock(facts.prefixed)
      } else {
        StartOverIndentedHtmlParagraph
      }
    FactReferenceDefinition => StartReferenceDefinition
    FactBlank => ConsumeBlankLine
    FactIndentation =>
      if facts.current_indent >= 4 {
        StartIndentedCode
      } else {
        match facts.after_prefix {
          FactThematicBreak => StartThematicBreak(true)
          FactHeading => StartHeading(true)
          FactUnorderedMarker => StartUnorderedList
          FactOrderedMarker => StartOrderedList
          FactBlockQuoteMarker => StartBlockQuote
          FactFence => StartCodeFence(true)
          FactHtmlBlock => StartHtmlBlock(true)
          _ => StartParagraph
        }
      }
    FactNewline => ConsumeNewline
    FactEnd => EndOfInput
    FactInline => StartParagraph
  }
}
