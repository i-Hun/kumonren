import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/set
import gleam/time/duration
import gleam/time/timestamp
import pog
import storage
import wiki
import wiki_checks as checks
import wiki_page as page

pub fn stale_at_ninety_days_since_confirmation_test() -> Nil {
  let now = timestamp.from_unix_seconds(1_800_000_000)
  let cutoff = timestamp.subtract(now, duration.hours(90 * 24))
  let later = timestamp.add(cutoff, duration.seconds(1))
  assert checks.issues(now, later, ["Plan"], ["minutes"], set.new()) == []
  assert checks.issues(now, cutoff, ["Plan"], ["minutes"], set.new())
    == ["stale"]
}

pub fn links_require_live_targets_in_the_same_team_test() -> Nil {
  use db, team <- database
  let other = create(db, team <> "-other", "Secret", [])
  let id = create(db, team, "Z project", [#("Release", "notes")])
  let ref =
    create(db, team, "Reference", [
      #("See [release](/wiki/" <> id <> "#date).", "wiki:" <> id),
    ])
  let foreign =
    create(db, team, "Foreign", [
      #("See wiki:" <> other <> ".", "notes"),
    ])
  let missing =
    create(db, team, "Missing", [
      #("Release", "/wiki/missing"),
    ])
  assert checks.inspect(db, team)
    == Ok([
      checks.Finding(foreign, "Foreign", ["broken_link"]),
      checks.Finding(missing, "Missing", ["broken_link"]),
    ])
  let assert Ok(Nil) = wiki.delete(db, id, [team])
  assert checks.inspect(db, team)
    == Ok([
      checks.Finding(foreign, "Foreign", ["broken_link"]),
      checks.Finding(missing, "Missing", ["broken_link"]),
      checks.Finding(ref, "Reference", ["broken_link"]),
    ])
}

pub fn malformed_web_links_are_not_citations_to_working_pages_test() -> Nil {
  let now = timestamp.from_unix_seconds(1_800_000_000)
  let check = fn(text, source) {
    checks.issues(now, now, [text], [source], set.new())
  }
  assert check(
      "See https://docs.invalid/wiki/example.",
      "http://localhost:8000",
    )
    == []
  assert check("[wiki:missing]", "https://docs.invalid") == ["broken_link"]
  assert check("See http://[::1]/", "minutes") == []
  assert check("See [plan](HTTP:/plan)", "person:alice")
    == ["broken_link", "missing_citation"]
  list.each(
    [
      "https://",
      "https:///path",
      "http:example.org",
      "https://a:bad",
      "https://a:99999",
      "https://a..org",
    ],
    fn(url) {
      assert check("Plan", url) == ["broken_link"]
    },
  )
}

fn database(run: fn(pog.Connection, String) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(pool) = storage.pool(process.new_name("wiki_checks"), url, 1)
  let assert Ok(started) = pog.start(pool)
  run(started.data, "team/" <> int.to_string(int.random(1_000_000_000)))
  process.send_exit(started.pid)
}

fn create(
  database: pog.Connection,
  scope: String,
  title: String,
  statements: List(#(String, String)),
) -> String {
  let subject = wiki.Subject(scope, page.Project, "", title)
  let assert Ok(id) =
    wiki.create(database, subject, statements, person: "alice")
  id
}

pub fn only_uncited_pages_are_reported_test() -> Nil {
  use db, team <- database
  let empty = create(db, team, "Empty", [])
  let mixed =
    create(db, team, "Mixed", [
      #("Attributed", "minutes"),
      #("Unsubstantiated", "person:alice"),
    ])
  let _ = create(db, team, "Complete", [#("Attributed", "minutes")])
  assert checks.inspect(db, team)
    == Ok([
      checks.Finding(empty, "Empty", ["missing_citation"]),
      checks.Finding(mixed, "Mixed", ["missing_citation"]),
    ])
}
