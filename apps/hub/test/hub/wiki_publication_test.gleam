//// A linked project, the personal collector and a selector accepting the
//// single candidate on every call. Only the provider is synthetic.

import exception
import gleam/erlang/process.{type Subject}
import gleam/http.{Get, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as session
import hub/company_people
import hub/context.{type Context, Context}
import hub/sql
import hub/support
import hub/wiki_collector
import hub/wiki_publisher
import hub/wiki_queue_support as queue
import hub/wiki_reach
import models
import pog
import rights
import storage
import wiki
import wiki_page as page
import wiki_projects
import wiki_sharing as sharing
import wisp/simulate

type Project {
  Project(
    hub: Context,
    admin: String,
    owner: String,
    browser: session.Browser,
    lead: String,
    reader: session.Browser,
    team: String,
    id: String,
    selections: Subject(String),
  )
}

fn provider(answer: fn(String) -> String) -> models.Provider {
  models.provider(fn(request) {
    let output =
      json.object([
        #("content", json.string(answer(request.input))),
        #("tool_calls", json.preprocessed_array([])),
      ])
    Ok(models.Answer(
      model: request.route,
      output: json.to_string(output),
      input_tokens: 80,
      output_tokens: 20,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    ))
  })
}

fn project(run: fn(Project) -> Nil) -> Nil {
  use db <- support.with_database
  queue.only_this_test(db)
  use admin <- company_people.with_administrator(db)
  let selections = process.new_subject()
  let select =
    provider(fn(input) {
      process.send(selections, input)
      "[0]"
    })
  let hub = support.hub(db, Some(select))
  let #(hub, browser, owner) = session.company(hub, "Owner")
  let #(_, reader, lead) = session.company(hub, "Lead")
  let name = company_people.team_of(db, admin, owner)
  company_people.lead(db, admin, name, lead)
  let team = "team/" <> name
  let personal = wiki_reach.personal(owner)
  let switch = fn(on) {
    list.each(["installation", team, personal], fn(scope) {
      let assert Ok(Nil) = wiki.switch(db, scope, on)
    })
  }
  switch(True)
  use <- exception.defer(fn() { switch(False) })
  let subject = wiki.Subject(personal, page.Project, "", "Deadline")
  let assert Ok(id) = wiki.create(db, subject, [], owner)
  run(Project(hub, admin, owner, browser, lead, reader, team, id, selections))
}

fn link(it: Project, review: Bool) -> Nil {
  let assert Ok(Nil) =
    sharing.link(
      it.hub.database,
      it.owner,
      it.id,
      it.team,
      "atlas",
      review,
      fn(tx, team) { wiki_reach.authorize(it.owner, rights.Write, tx, team) },
    )
  Nil
}

fn collect(it: Project, source: String, topic: String, date: String) -> Nil {
  let text = "Deadline: " <> date
  let message =
    session.message(it.browser, support.fresh("source"), source)
    |> session.with_key(it.browser.form_key)
  let assert #(202, _) = support.send(it.hub, message)
  let extractor =
    provider(fn(_) {
      let fact =
        json.object([
          #("kind", json.string("project")),
          #("title", json.string("Deadline")),
          #("topic", json.string(topic)),
          #("text", json.string(text)),
        ])
      json.object([#("facts", json.preprocessed_array([fact]))])
      |> json.to_string
    })
  assert wiki_collector.pass(Context(..it.hub, provider: Some(extractor)))
    == Ok(1)
  let assert Ok(found) =
    wiki.read(
      it.hub.database,
      it.id,
      [wiki_reach.personal(it.owner)],
      page.EverySection,
    )
  let assert [head, ..] = found.history
  assert list.any(head.statements, fn(one) {
    one.text == text && !one.by_person
  })
}

fn get(it: Project, who: session.Browser, path: String) -> String {
  let request = session.ask(who, Get, "/api/v1/wiki/" <> path)
  let assert #(200, body) = support.send(it.hub, request)
  body
}

pub fn a_salary_deadline_stays_personal_even_when_the_selector_accepts_everything_test() -> Nil {
  private_deadline("salary")
  private_deadline("deadline")
}

fn private_deadline(topic: String) -> Nil {
  use it <- project
  link(it, True)
  collect(it, "Salary review.\nDeadline: 2027-01-31", topic, "2027-01-31")
  assert wiki_publisher.pass(it.hub) == Ok(0)
  assert support.count(it.selections) == 0
  assert string.contains(get(it, it.browser, "sharing"), "\"facts\":[]")
  link(it, False)
  assert wiki_publisher.pass(it.hub) == Ok(0)
  assert support.count(it.selections) == 0
  let search = "pages?team=" <> string.drop_start(it.team, 5) <> "&q="
  assert string.contains(get(it, it.reader, search), "\"pages\":[]")
  collect(it, "Deadline: 2027-02-28", "deadline", "2027-02-28")
  assert wiki_publisher.pass(it.hub) == Ok(1)
  let assert Ok(prompt) = process.receive(it.selections, within: 0)
  assert string.contains(prompt, "2027-02-28")
  assert !string.contains(prompt, "2027-01-31")
  assert !string.contains(get(it, it.browser, "sharing"), "2027-01-31")
  let path = "pages/project-" <> string.drop_start(it.team, 5) <> ".atlas"
  let body =
    get(it, it.reader, path <> "?team=" <> string.drop_start(it.team, 5))
  assert string.contains(body, "Deadline: 2027-02-28")
  assert string.contains(body, "\"may_edit\":false")
  assert string.contains(body, "\"may_delete\":false")
  assert get(it, it.reader, path) == body
  assert !string.contains(body, "2027-01-31")
  assert string.contains(get(it, it.reader, search <> "2027-02-28"), "atlas")
  let absent = get(it, it.reader, search <> "2027-01-31")
  assert string.contains(absent, "\"pages\":[]")
}

fn contribution(it: Project, review: Bool) -> sharing.Fact {
  let db = it.hub.database
  let assert Ok(Nil) =
    wiki.save(
      db,
      it.id,
      [wiki_reach.personal(it.owner)],
      1,
      "Deadline",
      [#("Version: 1.2.3", "manual")],
      it.owner,
    )
  link(it, review)
  assert wiki_publisher.pass(it.hub) == Ok(1)
  let assert Ok([sharing.Link(facts: [fact], ..)]) = sharing.links(db, it.owner)
  assert fact.published != review
  fact
}

fn change_lead(
  db: pog.Connection,
  it: Project,
  role: option.Option(rights.Role),
) -> Nil {
  let assert Ok(rights.Done) =
    rights.change_role(
      rights.postgres(db),
      scope: it.team,
      member: it.lead,
      role:,
      seen: 1,
      person: it.admin,
    )
  Nil
}

pub fn a_reader_cannot_see_a_confirmation_made_after_removal_test() -> Nil {
  use it <- project
  use writer <- support.with_database
  let pending = contribution(it, True)
  let id = "project-" <> string.drop_start(it.team, 5) <> ".atlas"
  let assert Ok(Nil) = {
    use reader <- wiki_reach.snapshot(it.hub)
    let assert Ok(teams) = wiki_reach.teams(reader, it.lead)
    let assert Ok(scopes) = wiki_reach.on(reader, teams)
    assert scopes == [it.team]
    // The reader stays open. Both writes commit on the other connection
    // before the first query for contributors or published content.
    change_lead(writer, it, None)
    let assert Ok(Nil) =
      sharing.decide(writer, it.owner, pending.id, True, fn(tx, team) {
        wiki_reach.authorize(it.owner, rights.Write, tx, team)
      })
    let db = reader.database
    let eligible = fn(owner, team) { wiki_reach.contributor(db, owner, team) }
    assert wiki_projects.read(db, id, scopes, page.EverySection, eligible)
      == Error(wiki.NotFound)
    let found =
      wiki_projects.pages(db, scopes, page.EverySection, "1.2.3", 5, eligible)
    assert found == Ok([])
    Nil
  }
  assert string.contains(get(it, it.browser, "pages/" <> id), "1.2.3")
  let request = session.ask(it.reader, Get, "/api/v1/wiki/pages/" <> id)
  assert support.send(it.hub, request).0 == 404
}

fn await_blocked(tx: pog.Connection, attempts: Int) -> Nil {
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows {
    [] if attempts > 0 -> {
      process.sleep(10)
      await_blocked(tx, attempts - 1)
    }
    _ -> {
      assert waiting.count == 1
    }
  }
}

pub fn a_lead_demoted_while_waiting_cannot_replace_guidance_test() -> Nil {
  use it <- project
  use holder <- support.with_database
  use admin <- support.with_database
  let fact = contribution(it, False)
  let done = process.new_subject()
  let request =
    session.ask(it.reader, Put, "/api/v1/wiki/sharing")
    |> session.with_key(it.reader.form_key)
    |> simulate.json_body(
      json.object([
        #("action", json.string("guide")),
        #("team", json.string(string.drop_start(it.team, 5))),
        #("guidance", json.string("Only release status.")),
      ]),
    )
  let assert Ok(Nil) = {
    use tx <- storage.transaction(holder, fn(error) { error })
    let assert Ok(Nil) = wiki.switch(tx, it.team, True)
    process.spawn(fn() { process.send(done, support.send(it.hub, request).0) })
    await_blocked(tx, 200)
    change_lead(admin, it, Some(rights.Member))
    Ok(Nil)
  }
  assert process.receive(done, within: 3000) == Ok(404)
  assert sharing.guidance(holder, it.team) == Ok("")
  let assert Ok([link]) = sharing.links(holder, it.owner)
  assert link.facts == [fact]
}

pub fn a_role_change_waits_for_the_authorized_guidance_write_test() -> Nil {
  use it <- project
  use admin <- support.with_database
  let done = process.new_subject()
  let assert Ok(Nil) =
    sharing.guide(it.hub.database, it.team, "Only versions.", fn(tx, team) {
      let assert Ok(True) =
        wiki_reach.authorize(it.lead, rights.Publish, tx, team)
      process.spawn(fn() {
        change_lead(admin, it, Some(rights.Member))
        process.send(done, Nil)
      })
      await_blocked(tx, 200)
      Ok(True)
    })
  assert process.receive(done, within: 3000) == Ok(Nil)
  assert sharing.guidance(admin, it.team) == Ok("Only versions.")
}
