///|
#cfg(target="js")
extern "js" fn atomic_retention_gc_available() -> Bool =
  #| () => typeof globalThis.gc === "function" &&
  #|   typeof process?.memoryUsage === "function"

///|
#cfg(target="js")
extern "js" fn atomic_retention_collect() -> Unit =
  #| () => globalThis.gc()

///|
#cfg(target="js")
extern "js" fn atomic_retention_heap_used() -> Int32 =
  #| () => process.memoryUsage().heapUsed

///|
/// Run the retention assertion by compiling with:
/// `moon test --release --target js --no-run -p dowdiness/markdown`
/// and running `node --expose-gc` on the generated `markdown.whitebox_test.js`
/// with `"atomic_multi_edit_retention_wbtest.mbt:0-1"`.
/// Normal test runs skip when explicit GC is unavailable.
#cfg(target="js")
test "atomic multi-edit does not retain prior roots across 5000 batches" {
  guard atomic_retention_gc_available() else { return }
  let block_count = 2500
  let edit_count = 10
  let source = document_update_benchmark_source(block_count)
  let (forward, backward) = atomic_multi_edit_benchmark_pair(
    source, block_count, edit_count,
  )
  let parser = @loom.Parser(
    source,
    @cst.language,
    source_id=@diagnostic.SourceId("atomic-multi-edit-retention"),
  )
  let mut forward_next = true
  let mut checkpoint_heap = 0
  for iteration in 0..<5000 {
    if forward_next {
      ignore(
        parser.apply_changes(forward) catch {
          _ => abort("atomic multi-edit retention forward update failed")
        },
      )
    } else {
      ignore(
        parser.apply_changes(backward) catch {
          _ => abort("atomic multi-edit retention backward update failed")
        },
      )
    }
    assert_true(parser.snapshot().reuse_count > 0)
    forward_next = !forward_next
    if (iteration + 1) % 100 == 0 {
      atomic_retention_collect()
    }
    if iteration == 999 {
      atomic_retention_collect()
      checkpoint_heap = atomic_retention_heap_used()
    }
  }
  for _ in 0..<5 {
    atomic_retention_collect()
  }
  let final_heap = atomic_retention_heap_used()
  // Allow runtime and test-runner noise while rejecting linear old-root growth.
  assert_true(final_heap <= checkpoint_heap + 16 * 1024 * 1024)
  ignore(parser.snapshot().syntax)
}
