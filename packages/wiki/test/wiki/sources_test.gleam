import envoy
import gleam/erlang/process
import gleam/int
import gleam/option.{None, Some}
import gleam/string
import pog
import storage
import wiki
import wiki_sources.{Batch, Put, Remove} as sources

pub fn stale_workers_cannot_replace_pages_advance_or_report_failure_test() -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(pool) = storage.pool(process.new_name("wiki_sources"), url, 2)
  let assert Ok(started) = pog.start(pool)
  let db = started.data
  let scope = "team/sources-" <> int.to_string(int.random(1_000_000_000))
  let assert Ok(Nil) = wiki.switch(db, scope, True)
  let assert Ok(Nil) = wiki.switch(db, "installation", True)
  let source = sources.Source(scope, "issues", "tracker", "lead", "endpoint", 5)
  let allow = fn(_) { Ok(True) }
  let schedule = fn(minutes) {
    assert sources.configure(db, sources.Source(..source, minutes:), allow)
      == Ok(True)
  }
  schedule(5)
  let assert Ok(Some(old)) = sources.claim(db)
  assert sources.claim(db) == Ok(None)
  schedule(6)
  let assert Ok(Some(new)) = sources.claim(db)
  let put = Put("item", "v2", "Fixed", "Released", "https://tracker.example/42")
  assert sources.finish(db, new, Ok(Batch("opaque/A", [put])), allow)
    == Ok(True)
  assert sources.finish(db, old, Ok(Batch("late", [Remove("item")])), allow)
    == Ok(False)
  assert sources.finish(db, old, Error(Nil), allow) == Ok(False)
  let assert Ok([status]) = sources.status(db, scope)
  assert status.error == "" && status.last_success != ""
  schedule(7)
  let assert Ok(Some(again)) = sources.claim(db)
  assert again.cursor == "opaque/A"
  let broken =
    Put("bad", "v1", "Bad", "Wrong", "https://user:secret@example.org/")
  assert sources.finish(
      db,
      again,
      Ok(Batch("bad", [Remove("item"), broken])),
      allow,
    )
    == Ok(False)
  let assert Ok([page]) = sources.pages(db, scope, 0)
  assert page.title == "Fixed"
  let assert Ok([failed]) = sources.status(db, scope)
  assert failed.error == "sync_failed"
    && failed.last_success == status.last_success
  schedule(8)
  let assert Ok(Some(last)) = sources.claim(db)
  assert last.cursor == "opaque/A"
  let assert Ok(Nil) = wiki.switch(db, scope, False)
  assert sources.finish(db, last, Ok(Batch("gone", [Remove("item")])), allow)
    == Ok(False)
  let assert Ok(Nil) = wiki.switch(db, scope, True)
  let assert Ok([found]) = sources.pages(db, scope, 0)
  assert found == page
  schedule(9)
  let assert Ok(Some(lost)) = sources.claim(db)
  assert sources.finish(db, lost, Ok(Batch("gone", [Remove("item")])), fn(_) {
      Ok(False)
    })
    == Ok(False)
  assert sources.pages(db, scope, 0) == Ok([page])
  schedule(0)
  assert sources.pages(db, scope, 0) == Ok([])
  let assert Ok(Nil) = wiki.switch(db, scope, False)
  let assert Ok(Nil) = wiki.switch(db, "installation", False)
  process.send_exit(started.pid)
}

pub fn bounded_feed_requires_progress_and_a_single_decision_per_item_test() -> Nil {
  let item = Remove("issue-1")
  assert sources.valid_batch("a", Batch("a", []))
  assert !sources.valid_batch("a", Batch("a", [item]))
  assert !sources.valid_batch("a", Batch("b", [item, item]))
  assert !sources.valid_batch("a", Batch(string.repeat("c", 2049), [item]))
  assert !sources.valid_batch(
    "",
    Batch("next", [Put("x", "1", "x", "", "http://tracker.example")]),
  )
  assert !sources.valid_batch(
    "",
    Batch("next", [Put("x", "1", "x", "", "https://tracker.example:99999/")]),
  )
}
