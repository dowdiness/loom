///|
fn atomic_multi_edit_benchmark_pair(
  source : String,
  block_count : Int32,
  edit_count : Int32,
) -> (@text_change.ChangeSet, @text_change.ChangeSet) {
  let forward_changes : Array[@text_change.Edit] = []
  let backward_changes : Array[@text_change.Edit] = []
  for index in 0..<edit_count {
    let block = (index + 1) * block_count / (edit_count + 1)
    let start = source.find("Paragraph \{block}").unwrap()
    forward_changes.push(@text_change.Edit::{
      start,
      end: start + 1,
      text: "Z",
    })
    backward_changes.push(@text_change.Edit::{
      start,
      end: start + 1,
      text: "P",
    })
  }
  let source_length = source.length()
  let forward = @text_change.ChangeSet::without_source(
    old_length=source_length,
    edits=forward_changes[:],
  ) catch {
    _ => abort("atomic multi-edit benchmark forward ChangeSet failed")
  }
  let backward = @text_change.ChangeSet::without_source(
    old_length=source_length,
    edits=backward_changes[:],
  ) catch {
    _ => abort("atomic multi-edit benchmark backward ChangeSet failed")
  }
  (forward, backward)
}

///|
fn bench_atomic_multi_edit(
  b : @bench.T,
  edit_count : Int32,
  source_id : String,
) -> Unit {
  let block_count = 2500
  let source = document_update_benchmark_source(block_count)
  let (forward, backward) = atomic_multi_edit_benchmark_pair(
    source, block_count, edit_count,
  )
  let parser = @loom.Parser(
    source,
    @cst.language,
    source_id=@diagnostic.SourceId(source_id),
  )
  ignore(
    parser.apply_changes(forward) catch {
      _ => abort("atomic multi-edit benchmark preflight forward failed")
    },
  )
  if parser.snapshot().reuse_count == 0 {
    abort("atomic multi-edit benchmark expected incremental reuse on forward")
  }
  ignore(
    parser.apply_changes(backward) catch {
      _ => abort("atomic multi-edit benchmark preflight backward failed")
    },
  )
  if parser.snapshot().reuse_count == 0 {
    abort("atomic multi-edit benchmark expected incremental reuse on backward")
  }
  let mut forward_next = true
  b.bench(() => {
    if forward_next {
      ignore(
        parser.apply_changes(forward) catch {
          _ => abort("atomic multi-edit benchmark forward failed")
        },
      )
    } else {
      ignore(
        parser.apply_changes(backward) catch {
          _ => abort("atomic multi-edit benchmark backward failed")
        },
      )
    }
    b.keep(parser.snapshot().syntax)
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
