import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import pog
import storage
import wiki
import wiki/database/sql
import wiki_erasure as erasure
import wiki_page.{EverySection, Page, SectionOf} as page

fn database(run: fn(pog.Connection, String) -> Nil) -> Nil {
  with_pool(1, run)
}

fn with_pool(size: Int, run: fn(pog.Connection, String) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(pool) = storage.pool(process.new_name("wiki_test"), url, size)
  let assert Ok(started) = pog.start(pool)
  let person = "p-" <> int.to_string(int.random(1_000_000_000))
  run(started.data, person)
  process.send_exit(started.pid)
}

fn project(person: String, agent: String, title: String) -> wiki.Subject {
  wiki.Subject(scope: "personal/" <> person, kind: page.Project, agent:, title:)
}

fn titles(
  database: pog.Connection,
  person: String,
  sections: page.Sections,
  query: String,
) -> List(String) {
  let assert Ok(found) =
    wiki.pages(
      database,
      scopes: ["personal/" <> person],
      sections:,
      query:,
      limit: 10,
    )
  list.map(found, fn(head) { head.title })
}

pub fn the_section_of_an_agent_is_for_that_agent_and_its_person_test() -> Nil {
  use database, person <- database
  let assert Ok(_) =
    wiki.record(database, project(person, "", "All"), [#("one", "memory:1")])
  let assert Ok(id) =
    wiki.record(database, project(person, "team/a", "Note"), [
      #("two", "memory:2"),
    ])
  assert titles(database, person, EverySection, "") == ["All", "Note"]
  assert titles(database, person, SectionOf("team/a"), "") == ["All", "Note"]
  assert titles(database, person, SectionOf("team/b"), "") == ["All"]
  assert titles(database, person, SectionOf(""), "two") == []
  let scopes = ["personal/" <> person]
  assert wiki.read(database, id, scopes:, sections: SectionOf("team/b"))
    == Error(wiki.NotFound)
}

pub fn a_search_wants_every_word_test() -> Nil {
  use database, person <- database
  let assert Ok(_) =
    wiki.record(database, project(person, "", "Release"), [
      #("Ships on Friday", "memory:1"),
    ])
  assert titles(database, person, EverySection, "release friday") == ["Release"]
  assert titles(database, person, EverySection, "release monday") == []
  assert titles(database, person, EverySection, "100%") == []
}

// The agent and title are separated by a newline in the page id's input.
// Hold the same id for a different subject, so both writers can pass a check
// of the subject alone before either gets to insert the page.
fn first_claims(
  database: pog.Connection,
  person: String,
  write: fn(wiki.Subject, String) -> a,
) -> #(a, a) {
  let inbox = process.new_subject()
  let subject = project(person, "blue\nsky", "Mine")
  let assert Error(pog.TransactionRolledBack(Nil)) =
    pog.transaction(database, fn(transaction) {
      let holder = project(person, "blue", "sky\nmine")
      let assert Ok(_) = wiki.create(transaction, holder, [], person:)
      list.each(["one", "two"], fn(text) {
        process.spawn(fn() { process.send(inbox, write(subject, text)) })
        Nil
      })
      wait_for_writers(transaction, 2, 200)
      Error(Nil)
    })
  let assert Ok(first) = process.receive(inbox, within: 5000)
  let assert Ok(second) = process.receive(inbox, within: 5000)
  #(first, second)
}

fn wait_for_writers(
  transaction: pog.Connection,
  count: Int,
  tries: Int,
) -> Nil {
  let assert Ok(found) = sql.waiting(transaction)
  case list.length(found.rows) >= count, tries {
    True, _ -> Nil
    False, 0 -> panic as "writers must be waiting for the page"
    False, _ -> {
      process.sleep(10)
      wait_for_writers(transaction, count, tries - 1)
    }
  }
}

pub fn concurrent_creators_get_one_page_and_one_exists_test() -> Nil {
  use database, person <- with_pool(3)
  let #(first, second) =
    first_claims(database, person, fn(subject, text) {
      wiki.create(database, subject, [#(text, "memory:1")], person:)
    })
  let assert Ok(id) = result.or(first, second)
  assert list.contains([first, second], Error(wiki.Exists(id)))
}

pub fn concurrent_first_records_write_two_versions_of_one_page_test() -> Nil {
  use database, person <- with_pool(3)
  let #(first, second) =
    first_claims(database, person, fn(subject, text) {
      wiki.record(database, subject, [#(text, "memory:1")])
    })
  let assert Ok(id) = first
  assert second == Ok(id)
  let scopes = ["personal/" <> person]
  let assert Ok(Page(history: [latest, original], ..)) =
    wiki.read(database, id, scopes:, sections: EverySection)
  assert latest.number == 2
  assert latest.statements != original.statements
}

pub fn an_id_collision_does_not_give_one_subject_anothers_page_test() -> Nil {
  use database, person <- database
  let subject = project(person, "blue", "sky\nmine")
  let other = project(person, "blue\nsky", "Mine")
  let assert Ok(_) = wiki.record(database, subject, [#("private", "memory:1")])
  assert wiki.create(database, other, [], person:) == Error(wiki.NotFound)
  assert wiki.record(database, other, []) == Error(wiki.NotFound)
}

pub fn the_title_limit_counts_code_points_test() -> Nil {
  use database, person <- database
  let title = string.repeat("e\u{0301}", 100)
  let assert Ok(id) =
    wiki.create(database, project(person, "", title), [], person:)
  let long = title <> "x"
  assert wiki.create(database, project(person, "", long), [], person:)
    == Error(wiki.Invalid("title"))
  assert wiki.save(
      database,
      id,
      scopes: ["personal/" <> person],
      seen: 1,
      title: long,
      statements: [],
      person:,
    )
    == Error(wiki.Invalid("title"))
}

pub fn the_agent_limit_counts_code_points_test() -> Nil {
  use database, person <- database
  let agent = string.repeat("e\u{0301}", 100)
  let assert Ok(_) = wiki.record(database, project(person, agent, "Note"), [])
  assert wiki.record(database, project(person, agent <> "x", "Note"), [])
    == Error(wiki.Invalid("agent"))
}

pub fn the_statement_limit_counts_code_points_test() -> Nil {
  use database, person <- database
  let subject = project(person, "", "Note")
  let text = string.repeat("e\u{0301}", 1000)
  let assert Ok(_) = wiki.record(database, subject, [#(text, "memory:1")])
  assert wiki.record(database, subject, [#(text <> "x", "memory:1")])
    == Error(wiki.Invalid("statements"))
}

pub fn the_source_limit_counts_code_points_test() -> Nil {
  use database, person <- database
  let subject = project(person, "", "Note")
  let source = string.repeat("e\u{0301}", 250)
  let assert Ok(_) = wiki.record(database, subject, [#("text", source)])
  assert wiki.record(database, subject, [#("text", source <> "x")])
    == Error(wiki.Invalid("statements"))
}

pub fn a_deleted_page_is_not_made_again_test() -> Nil {
  use database, person <- database
  let subject = project(person, "", "Gone")
  let assert Ok(id) = wiki.record(database, subject, [#("one", "memory:1")])
  let scopes = ["personal/" <> person]
  let assert Ok(Nil) = wiki.delete(database, id, scopes:)
  assert wiki.record(database, subject, [#("one", "memory:1")])
    == Error(wiki.Deleted)
  assert titles(database, person, EverySection, "") == []
  // The person may still make it themself.
  let assert Ok(_) = wiki.create(database, subject, [], person:)
  assert titles(database, person, EverySection, "") == ["Gone"]
}

pub fn a_removed_statement_does_not_come_back_test() -> Nil {
  use database, person <- database
  let subject = project(person, "", "Stack")
  let given = [#("wrong", "memory:1"), #("right", "memory:2")]
  let assert Ok(id) = wiki.record(database, subject, given)
  let scopes = ["personal/" <> person]
  let assert Ok(Nil) =
    wiki.save(
      database,
      id,
      scopes:,
      seen: 1,
      title: "Stack",
      statements: [#("right", "memory:2")],
      person:,
    )
  let assert Ok(_) = wiki.record(database, subject, given)
  let assert Ok(Page(history: [current, ..], ..)) =
    wiki.read(database, id, scopes:, sections: EverySection)
  assert list.map(current.statements, fn(one) { one.text }) == ["right"]
}

pub fn a_recreated_page_still_refuses_a_withdrawn_source_test() -> Nil {
  use database, person <- database
  let subject = project(person, "", "Rebuilt")
  let scopes = [subject.scope]
  let assert Ok(id) = wiki.record(database, subject, [#("wrong", "memory:1")])
  let assert Ok(Nil) =
    wiki.save(
      database,
      id,
      scopes:,
      seen: 1,
      title: subject.title,
      statements: [],
      person:,
    )
  let assert Ok(Nil) = wiki.delete(database, id, scopes:)
  assert wiki.create(database, subject, [], person:) == Ok(id)
  let given = [#("reworded", "memory:1"), #("new", "memory:2")]
  assert wiki.record(database, subject, given) == Ok(id)
  let assert Ok(Page(history: [current, recreated], ..)) =
    wiki.read(database, id, scopes:, sections: EverySection)
  assert recreated.statements == []
  assert list.map(current.statements, fn(one) { one.text }) == ["new"]
}

pub fn an_erased_person_leaves_no_page_and_no_name_test() -> Nil {
  use database, person <- database
  let assert Ok(_) =
    wiki.record(database, project(person, "", "Mine"), [#("one", "memory:1")])
  let team = "team/" <> person
  let subject =
    wiki.Subject(scope: team, kind: page.Project, agent: "", title: "Ours")
  let statements = [
    #("their words", "person:" <> person),
    #("kept", "memory:2"),
  ]
  let assert Ok(id) = wiki.create(database, subject, statements, person:)
  let assert Ok(Nil) = erasure.person(database, person)
  assert titles(database, person, EverySection, "") == []
  assert wiki.save(database, id, [team], 1, "Ours", statements, "other")
    == Error(wiki.Overtaken)
  let assert Ok(Page(history: [current, original], ..)) =
    wiki.read(database, id, scopes: [team], sections: EverySection)
  assert original.author == "erased"
  assert list.map(current.statements, fn(one) { one.text }) == ["kept"]
  assert current.statements == original.statements
}

pub fn erasure_sees_the_copy_made_by_an_uncommitted_save_test() -> Nil {
  use database, person <- with_pool(2)
  let subject = project(person, "", "Release")
  let scope = subject.scope
  let source = "2026-05-14 conversation:weekly:1"
  let quotes = [#("Friday", source)]
  let assert Ok(id) = wiki.record(database, subject, quotes)
  let inbox = process.new_subject()
  let assert Ok(Nil) =
    pog.transaction(database, fn(transaction) {
      assert wiki.save(transaction, id, [scope], 1, "Renamed", quotes, person)
        == Ok(Nil)
      process.spawn(fn() {
        let gone =
          pog.transaction(database, fn(other) {
            erasure.personal_sources(other, scope, [source])
          })
        process.send(inbox, gone)
      })
      wait_for_writers(transaction, 1, 200)
      Ok(Nil)
    })
  let assert Ok(Ok(Nil)) = process.receive(inbox, within: 5000)
  let found = only_page(database, scope)
  assert found.head.title == "Renamed"
  assert list.all(found.history, fn(version) { version.statements == [] })
}

fn only_page(database: pog.Connection, scope: String) -> page.Page {
  let scopes = [scope]
  let assert Ok([head]) =
    wiki.pages(database, scopes:, sections: EverySection, query: "", limit: 2)
  let assert Ok(found) =
    wiki.read(database, head.id, scopes:, sections: EverySection)
  found
}

pub fn erasing_newer_evidence_undoes_marks_in_every_version_test() -> Nil {
  use database, person <- database
  let subject = project(person, "", "Release")
  let scope = subject.scope
  let old = "2026-05-11 memory:42"
  let new = "2026-05-14 conversation:weekly:1"
  let assert Ok(Nil) =
    pog.transaction(database, fn(transaction) {
      assert wiki.collect(transaction, subject, "Monday", old, "date")
        == Ok(True)
      assert wiki.collect(transaction, subject, "Friday", new, "date")
        == Ok(True)
      assert wiki.collect(transaction, subject, "Friday", new, "date")
        == Ok(False)
      assert wiki.collect(transaction, subject, "Paris", new, "place")
        == Ok(True)
      let assert Page(head:, history: [current, ..]) =
        only_page(transaction, scope)
      let changed = [
        #("[Superseded 2026-05-14] Monday", old),
        #("Friday", new),
        #("Rome", new),
      ]
      let save = fn(seen) {
        wiki.save(
          transaction,
          head.id,
          [scope],
          seen,
          "Release",
          changed,
          person,
        )
      }
      assert save(current.number) == Ok(Nil)
      assert wiki.collect(transaction, subject, "Paris", new, "place")
        == Ok(False)
      assert erasure.personal_sources(transaction, scope, [new]) == Ok(Nil)
      assert save(current.number + 1) == Error(wiki.Overtaken)
      let assert Page(history: [latest, ..] as history, ..) =
        only_page(transaction, scope)
      assert latest.statements
        == [
          page.Statement("Monday", old, False),
          page.Statement("Rome", "person:" <> person, True),
        ]
      assert list.all(history, fn(version) {
        list.all(version.statements, fn(one) {
          one.source != new && !string.contains(one.text, "Superseded")
        })
      })
      Ok(Nil)
    })
  Nil
}

pub fn erasing_the_only_evidence_hides_the_page_and_fences_old_edits_test() -> Nil {
  use database, person <- database
  let subject = project(person, "", "Release")
  let scope = subject.scope
  let other = project(person <> "-other", "", "Release")
  let source = "2026-06-01 conversation:weekly:1"
  let assert Ok(Nil) =
    pog.transaction(database, fn(transaction) {
      assert wiki.collect(transaction, subject, "Mine", source, "") == Ok(True)
      assert wiki.collect(transaction, other, "Other", source, "") == Ok(True)
      let head = only_page(transaction, scope).head
      assert erasure.personal_sources(transaction, scope, [source]) == Ok(Nil)
      assert titles(transaction, person, EverySection, "") == []
      assert wiki.read(transaction, head.id, [scope], EverySection)
        == Error(wiki.NotFound)
      assert titles(transaction, person <> "-other", EverySection, "Other")
        == ["Release"]
      assert wiki.collect(
          transaction,
          subject,
          "New",
          "2026-06-02 memory:2",
          "",
        )
        == Ok(True)
      assert wiki.save(
          transaction,
          head.id,
          [scope],
          head.version,
          "Release",
          [
            #("Mine", source),
          ],
          person,
        )
        == Error(wiki.Overtaken)
      let assert Page(history: [current], ..) = only_page(transaction, scope)
      assert current.statements
        == [
          page.Statement("New", "2026-06-02 memory:2", False),
        ]
      assert wiki.delete(transaction, head.id, [scope]) == Ok(Nil)
      assert wiki.collect(transaction, subject, "New", source, "") == Ok(False)
      Ok(Nil)
    })
  Nil
}
