import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import pog
import storage
import wiki
import wiki_erasure as erasure
import wiki_page.{EverySection, Page, SectionOf} as page

fn database(run: fn(pog.Connection, String) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(pool) = storage.pool(process.new_name("wiki_test"), url, 1)
  let assert Ok(started) = pog.start(pool)
  let person = "p-" <> int.to_string(int.random(1_000_000_000))
  run(started.data, person)
  process.send_exit(started.pid)
}

fn project(person: String, agent: String, title: String) -> wiki.Subject {
  wiki.Subject(scope: "personal/" <> person, kind: page.Project, agent:, title:)
}

fn titles(
  db: pog.Connection,
  person: String,
  sections: page.Sections,
  query: String,
) -> List(String) {
  let assert Ok(found) =
    wiki.pages(
      db,
      scopes: ["personal/" <> person],
      sections:,
      query:,
      limit: 10,
    )
  list.map(found, fn(head) { head.title })
}

pub fn the_section_of_an_agent_is_for_that_agent_and_its_person_test() -> Nil {
  use db, person <- database
  let assert Ok(_) =
    wiki.record(db, project(person, "", "All"), [#("one", "memory:1")])
  let assert Ok(id) =
    wiki.record(db, project(person, "team/a", "Note"), [#("two", "memory:2")])
  assert titles(db, person, EverySection, "") == ["All", "Note"]
  assert titles(db, person, SectionOf("team/a"), "") == ["All", "Note"]
  assert titles(db, person, SectionOf("team/b"), "") == ["All"]
  assert titles(db, person, SectionOf(""), "two") == []
  let scopes = ["personal/" <> person]
  assert wiki.read(db, id, scopes:, sections: SectionOf("team/b"))
    == Error(wiki.NotFound)
}

pub fn a_search_wants_every_word_test() -> Nil {
  use db, person <- database
  let assert Ok(_) =
    wiki.record(db, project(person, "", "Release"), [
      #("Ships on Friday", "memory:1"),
    ])
  assert titles(db, person, EverySection, "release friday") == ["Release"]
  assert titles(db, person, EverySection, "release monday") == []
  assert titles(db, person, EverySection, "100%") == []
}

pub fn a_deleted_page_is_not_made_again_test() -> Nil {
  use db, person <- database
  let subject = project(person, "", "Gone")
  let assert Ok(id) = wiki.record(db, subject, [#("one", "memory:1")])
  let scopes = ["personal/" <> person]
  let assert Ok(Nil) = wiki.delete(db, id, scopes:)
  assert wiki.record(db, subject, [#("one", "memory:1")]) == Error(wiki.Deleted)
  assert titles(db, person, EverySection, "") == []
  // The person may still make it themself.
  let assert Ok(_) = wiki.create(db, subject, [], person:)
  assert titles(db, person, EverySection, "") == ["Gone"]
}

pub fn a_removed_statement_does_not_come_back_test() -> Nil {
  use db, person <- database
  let subject = project(person, "", "Stack")
  let given = [#("wrong", "memory:1"), #("right", "memory:2")]
  let assert Ok(id) = wiki.record(db, subject, given)
  let scopes = ["personal/" <> person]
  let assert Ok(Nil) =
    wiki.save(
      db,
      id,
      scopes:,
      seen: 1,
      title: "Stack",
      statements: [#("right", "memory:2")],
      person:,
    )
  let assert Ok(_) = wiki.record(db, subject, given)
  let assert Ok(Page(history: [current, ..], ..)) =
    wiki.read(db, id, scopes:, sections: EverySection)
  assert list.map(current.statements, fn(one) { one.text }) == ["right"]
}

pub fn an_erased_person_leaves_no_page_and_no_name_test() -> Nil {
  use db, person <- database
  let assert Ok(_) =
    wiki.record(db, project(person, "", "Mine"), [#("one", "memory:1")])
  let team = "team/" <> person
  let subject =
    wiki.Subject(scope: team, kind: page.Project, agent: "", title: "Ours")
  let statements = [
    #("their words", "person:" <> person),
    #("kept", "memory:2"),
  ]
  let assert Ok(id) = wiki.create(db, subject, statements, person:)
  let assert Ok(Nil) = erasure.person(db, person)
  assert titles(db, person, EverySection, "") == []
  let assert Ok(Page(history: [current], ..)) =
    wiki.read(db, id, scopes: [team], sections: EverySection)
  assert current.author == "erased"
  assert list.map(current.statements, fn(one) { one.text }) == ["kept"]
}
