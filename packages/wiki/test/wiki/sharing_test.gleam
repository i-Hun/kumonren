import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import pog
import storage
import wiki
import wiki_erasure
import wiki_page as page
import wiki_projects
import wiki_sharing as sharing

const version = #("Version", "1.2.3")

fn allowed(_: pog.Connection, _: String) -> Result(Bool, storage.Failure) {
  Ok(True)
}

fn linked(run: fn(pog.Connection, String, String, String) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(pool) = storage.pool(process.new_name("sharing"), url, 1)
  let assert Ok(started) = pog.start(pool)
  // Roll back even the global switch. Other tests can have their own links.
  let assert Error(pog.TransactionRolledBack(Nil)) =
    pog.transaction(started.data, fn(db) {
      let owner = "p-" <> int.to_string(int.random(1_000_000_000))
      let scope = "personal/" <> owner
      let team = "team/" <> owner
      list.each(["installation", scope, team], fn(scope) {
        let assert Ok(Nil) = wiki.switch(db, scope, True)
      })
      let subject = wiki.Subject(scope, page.Project, "", "Private")
      let assert Ok(id) =
        wiki.create(db, subject, [#("Version: 1.2.3", "private")], owner)
      let assert Ok(Nil) =
        sharing.link(db, owner, id, team, "atlas", False, allowed)
      run(db, owner, team, id)
      Error(Nil)
    })
  process.send_exit(started.pid)
}

fn lookup(db: pog.Connection, team: String) -> List(page.Head) {
  let assert Ok(found) =
    wiki_projects.pages(db, [team], page.EverySection, "1.2.3", 10, fn(_, _) {
      Ok(True)
    })
  found
}

pub fn a_revocation_outlives_a_relink_and_old_answers_test() -> Nil {
  use db, owner, team, id <- linked
  let assert Ok(Some(job)) = sharing.claim(db)
  assert job.person == owner
  assert sharing.finish(db, job, [version], allowed) == Ok(1)
  let assert Ok(None) = sharing.claim(db)
  let assert [head] = lookup(db, team)
  let assert Ok([sharing.Link(facts: [fact], ..)]) = sharing.links(db, owner)
  assert fact.published
  assert sharing.decide(db, owner, fact.id, False, allowed) == Ok(Nil)
  assert sharing.finish(db, job, [version], allowed) == Ok(0)
  assert lookup(db, team) == []
  assert wiki_projects.read(db, head.id, [team], page.EverySection, fn(_, _) {
      Ok(True)
    })
    == Error(wiki.NotFound)
  assert sharing.unlink(db, owner, id) == Ok(Nil)
  assert sharing.link(db, owner, id, team, "atlas", False, allowed) == Ok(Nil)
  let assert Ok(Some(next)) = sharing.claim(db)
  assert sharing.finish(db, next, [version], allowed) == Ok(0)
  assert lookup(db, team) == []
}

pub fn a_lease_cannot_follow_a_move_edit_or_erasure_test() -> Nil {
  use db, owner, team, id <- linked
  let assert Ok(Some(first)) = sharing.claim(db)
  assert sharing.link(db, owner, id, team, "next", False, allowed) == Ok(Nil)
  assert sharing.finish(db, first, [version], allowed) == Ok(0)
  let assert Ok(Some(second)) = sharing.claim(db)
  let scope = "personal/" <> owner
  assert wiki.save(
      db,
      id,
      [scope],
      1,
      "Other",
      [#("Version: 1.2.3", "x")],
      owner,
    )
    == Ok(Nil)
  assert sharing.finish(db, second, [version], allowed) == Ok(0)
  let assert Ok(Some(third)) = sharing.claim(db)
  assert sharing.finish(db, third, [version], allowed) == Ok(1)
  let assert [head] = lookup(db, team)
  assert head.title == "next"
  assert wiki_erasure.sources(db, ["x"]) == Ok(Nil)
  assert lookup(db, team) == []
  let assert Ok(Some(last)) = sharing.claim(db)
  assert wiki_erasure.person(db, owner) == Ok(Nil)
  assert sharing.finish(db, last, [version], allowed) == Ok(0)
  assert sharing.links(db, owner) == Ok([])
}

pub fn changing_guidance_or_review_fences_an_admitted_call_test() -> Nil {
  use db, owner, team, id <- linked
  let assert Ok(Some(first)) = sharing.claim(db)
  assert sharing.inputs(db, first, allowed) == Ok(Some(["Version: 1.2.3"]))
  assert sharing.guide(db, team, "Only versions", allowed) == Ok(Nil)
  assert sharing.finish(db, first, [version], allowed) == Ok(0)
  let assert Ok(Some(second)) = sharing.claim(db)
  assert second.guidance == "Only versions"
  assert sharing.link(db, owner, id, team, "atlas", True, allowed) == Ok(Nil)
  assert sharing.finish(db, second, [version], allowed) == Ok(0)
  let assert Ok(Some(third)) = sharing.claim(db)
  assert sharing.finish(db, third, [version], allowed) == Ok(1)
  assert lookup(db, team) == []
  assert sharing.guide(db, team, "Only versions", allowed) == Ok(Nil)
  assert sharing.link(db, owner, id, team, "atlas", True, allowed) == Ok(Nil)
  assert sharing.claim(db) == Ok(None)
  let assert Ok([sharing.Link(facts: [fact], ..)]) = sharing.links(db, owner)
  assert !fact.published
}

pub fn a_private_or_unclear_topic_cannot_lend_its_words_to_a_project_test() -> Nil {
  use db, owner, _, _ <- linked
  let subject = wiki.Subject("personal/" <> owner, page.Project, "", "Private")
  let add = fn(date, text, topic) {
    let assert Ok(True) = wiki.collect(db, subject, text, date, topic)
    Nil
  }
  add("2027-01-01", "Deadline: 2027-04-01", "deadline")
  add("2027-01-02", "Deadline: 2027-04-02", "deadline")
  add("2027-01-03", "Deadline: 2027-04-03", "status")
  add("2027-01-04", "Release status: blocked", "meeting")
  add("2027-01-05", "Version: 2.0.0", "")
  let assert Ok(Some(first)) = sharing.claim(db)
  assert sharing.inputs(db, first, allowed) == Ok(Some(["Version: 1.2.3"]))
  // A newer, ineligible correction must not resurrect an earlier date.
  add("2027-01-06", "There is no deadline.", "deadline")
  add("2027-01-07", "Release status: shipped", "status")
  add("2027-01-08", "Release status: shipped", "salary")
  let assert Ok(Some(next)) = sharing.claim(db)
  assert sharing.inputs(db, next, allowed) == Ok(Some(["Version: 1.2.3"]))
}

pub fn no_approval_or_publication_after_authority_is_lost_test() -> Nil {
  use db, owner, team, id <- linked
  let denied = fn(_, _) { Ok(False) }
  let assert Ok(Some(first)) = sharing.claim(db)
  assert sharing.finish(db, first, [version], denied) == Ok(0)
  assert sharing.link(db, owner, id, team, "atlas", True, allowed) == Ok(Nil)
  let assert Ok(Some(next)) = sharing.claim(db)
  assert sharing.finish(db, next, [version], allowed) == Ok(1)
  let assert Ok([sharing.Link(facts: [fact], ..)]) = sharing.links(db, owner)
  assert !fact.published
  assert sharing.decide(db, owner, fact.id, True, denied)
    == Error(wiki.NotFound)
  assert lookup(db, team) == []
  assert sharing.decide(db, owner, fact.id, True, allowed) == Ok(Nil)
  assert wiki_projects.pages(db, [team], page.EverySection, "", 10, fn(_, _) {
      Ok(False)
    })
    == Ok([])
  assert sharing.decide(db, owner, fact.id, False, denied) == Ok(Nil)
  assert lookup(db, team) == []
}
