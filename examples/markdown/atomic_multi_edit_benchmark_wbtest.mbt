///|
fn atomic_multi_edit_benchmark_offsets(
  source : String,
  block_count : Int32,
  edit_count : Int32,
) -> Array[Int32] {
  let offsets : Array[Int32] = []
  for index in 0..<edit_count {
    let block = (index + 1) * block_count / (edit_count + 1)
    offsets.push(source.find("Paragraph \{block}").unwrap())
  }
  offsets
}

///|
fn atomic_multi_edit_benchmark_changes(
  source_length : Int32,
  offsets : Array[Int32],
  inserted : String,
) -> @text_change.ChangeSet {
  let changes = offsets.map(start => {
    @text_change.TextChange::ReplaceRange(start~, delete_len=1, inserted~)
  })
  @text_change.ChangeSet::ChangeSet(source_length~, changes~) catch {
    _ => abort("atomic multi-edit benchmark ChangeSet failed")
  }
}

///|
fn bench_atomic_multi_edit(
  b : @bench.T,
  edit_count : Int32,
  source_id : String,
) -> Unit {
  let block_count = 2500
  let source = document_update_benchmark_source(block_count)
  let offsets = atomic_multi_edit_benchmark_offsets(
    source, block_count, edit_count,
  )
  let forward = atomic_multi_edit_benchmark_changes(
    source.length(),
    offsets,
    "Z",
  )
  let backward = atomic_multi_edit_benchmark_changes(
    source.length(),
    offsets,
    "P",
  )
  let parser = @reactive.ReactiveParser(
    @diagnostic.SourceId(source_id),
    source,
    markdown_language,
  )
  parser.apply_changes(forward) catch {
    _ => abort("atomic multi-edit benchmark preflight forward failed")
  }
  if parser.snapshot().read_or_abort().reuse_count == 0 {
    abort("atomic multi-edit benchmark expected incremental reuse on forward")
  }
  parser.apply_changes(backward) catch {
    _ => abort("atomic multi-edit benchmark preflight backward failed")
  }
  if parser.snapshot().read_or_abort().reuse_count == 0 {
    abort("atomic multi-edit benchmark expected incremental reuse on backward")
  }
  let mut forward_next = true
  b.bench(() => {
    if forward_next {
      parser.apply_changes(forward) catch {
        _ => abort("atomic multi-edit benchmark forward failed")
      }
    } else {
      parser.apply_changes(backward) catch {
        _ => abort("atomic multi-edit benchmark backward failed")
      }
    }
    b.keep(parser.syntax_tree().read_or_abort())
    forward_next = !forward_next
  })
}

///|
test "atomic multi-edit: 2500 blocks, 10 edits" (b : @bench.T) {
  bench_atomic_multi_edit(b, 10, "atomic-multi-edit-benchmark-10")
}

///|
test "atomic multi-edit: 2500 blocks, 32 edits" (b : @bench.T) {
  bench_atomic_multi_edit(b, 32, "atomic-multi-edit-benchmark-32")
}

///|
test "atomic multi-edit: 2500 blocks, 100 edits" (b : @bench.T) {
  bench_atomic_multi_edit(b, 100, "atomic-multi-edit-benchmark-100")
}
