//// Who may read how a sandbox ran or ended, what of it, and what is written
//// about the reading.

import audit
import gleam/erlang/process
import gleam/http.{Get}
import gleam/option.{None}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context}
import hub/router
import hub/sandbox_launcher_support as launcher
import hub/support
import people
import rights
import wisp/simulate

pub fn a_person_reads_their_own_and_only_known_fields_test() -> Nil {
  use database <- support.with_database
  let #(context, ann, id) =
    api_session_support.company(support.hub(database, None), "Ann")
  use context, asked <- launcher.with_launcher(context, launcher.killed)
  let mark = log.mark(database)
  let #(status, body) = read(context, ann, "/api/v1/sandbox")
  assert status == 200
  assert process.receive(asked, 0) == Ok(id)
  assert string.contains(body, "\"OOMKilled\"")
  assert string.contains(body, "\"exit_code\":137")
  assert !string.contains(body, launcher.marker)
  assert !string.contains(body, "message")
  let entries = log.named(log.after(database, mark), "sandbox.diagnostics")
  assert log.who(entries)
    == [#("sandbox.diagnostics", audit.Person(id), None, audit.Allowed)]
  assert log.targeting(entries, "person/" <> id) == entries
  assert !string.contains(string.inspect(entries), "OOMKilled")
}

/// A word that is not on the list is told as `Other`, and an answer of another
/// shape is not passed on at all.
pub fn what_a_program_could_choose_reaches_no_answer_test() -> Nil {
  use database <- support.with_database
  let #(context, ann, _) =
    api_session_support.company(support.hub(database, None), "Ann")
  {
    use context, _ <- launcher.with_launcher(context, launcher.talkative)
    let #(status, body) = read(context, ann, "/api/v1/sandbox")
    assert status == 200
    assert string.contains(body, "\"reason\":\"Other\"")
    assert !string.contains(body, launcher.marker)
  }
  let odd = fn(name) {
    string.replace(launcher.killed(name), "broken", launcher.marker)
  }
  use context, _ <- launcher.with_launcher(context, odd)
  let #(status, body) = read(context, ann, "/api/v1/sandbox")
  assert status == 503
  assert !string.contains(body, launcher.marker)
}

/// The launcher answers only after `meanwhile`, as a slow one would.
fn read_across(
  context: Context,
  browser: Browser,
  path: String,
  meanwhile: fn() -> Nil,
) -> #(Int, String) {
  let held = process.new_subject()
  let slow = fn(name) {
    let go = process.new_subject()
    process.send(held, go)
    let assert Ok(Nil) = process.receive(go, 5000)
    launcher.killed(name)
  }
  use context, _ <- launcher.with_launcher(context, slow)
  let answers = process.new_subject()
  process.spawn(fn() { process.send(answers, read(context, browser, path)) })
  let assert Ok(go) = process.receive(held, 5000)
  meanwhile()
  process.send(go, Nil)
  let assert Ok(answer) = process.receive(answers, 5000)
  answer
}

pub fn a_right_that_ends_while_the_launcher_answers_gives_nothing_test() -> Nil {
  use database <- support.with_database
  let #(context, admin, admin_id) =
    api_session_support.company(support.hub(database, None), "Admin")
  let #(context, bob, bob_id) = api_session_support.company(context, "Bob")
  let of_bob = "/api/v1/people/" <> bob_id <> "/sandbox"
  let mark = log.mark(database)

  company_people.appointed(database, admin_id, fn() {
    let held = read_across(context, admin, of_bob, fn() { Nil })
    assert held.0 == 200
    let taken =
      read_across(context, admin, of_bob, fn() {
        let assert Ok(Nil) =
          rights.remove_person(
            rights.postgres(database),
            member: admin_id,
            by: "installation",
          )
        Nil
      })
    assert taken.0 == 403
    assert !string.contains(taken.1, "OOMKilled")
  })
  let shut =
    read_across(context, bob, "/api/v1/sandbox", fn() {
      let assert Ok(Nil) =
        people.disable(
          context.people,
          person_id: bob_id,
          by: audit.Installation,
        )
      Nil
    })
  assert shut.0 == 401
  assert !string.contains(shut.1, "OOMKilled")
  let entries = log.named(log.after(database, mark), "sandbox.diagnostics")
  assert log.who(entries)
    == [
      #("sandbox.diagnostics", audit.Person(admin_id), None, audit.Allowed),
      #("sandbox.diagnostics", audit.Person(admin_id), None, audit.Allowed),
      #("sandbox.diagnostics", audit.Person(admin_id), None, audit.Denied),
      #("sandbox.diagnostics", audit.Person(bob_id), None, audit.Allowed),
    ]
}

/// What somebody asked with is not written down unless it names a person.
pub fn a_refusal_for_nobody_is_logged_under_a_fixed_name_test() -> Nil {
  use database <- support.with_database
  let #(context, admin, admin_id) =
    api_session_support.company(support.hub(database, None), "Admin")
  let #(context, bob, bob_id) = api_session_support.company(context, "Bob")
  let asked = "/api/v1/people/" <> launcher.marker <> "/sandbox"
  let mark = log.mark(database)
  assert read(context, bob, asked).0 == 403
  company_people.appointed(database, admin_id, fn() {
    assert read(context, admin, asked).0 == 404
  })
  let entries = log.named(log.after(database, mark), "sandbox.diagnostics")
  assert log.who(entries)
    == [
      #("sandbox.diagnostics", audit.Person(bob_id), None, audit.Denied),
      #("sandbox.diagnostics", audit.Person(admin_id), None, audit.Denied),
    ]
  assert log.targeting(entries, "person/unresolved") == entries
  assert !string.contains(string.inspect(entries), launcher.marker)
}

pub fn an_administrator_reads_another_persons_while_they_are_one_test() -> Nil {
  use database <- support.with_database
  let #(context, admin, admin_id) =
    api_session_support.company(support.hub(database, None), "Admin")
  let #(_, bob, bob_id) = api_session_support.company(context, "Bob")
  use context, asked <- launcher.with_launcher(context, launcher.killed)
  let of_bob = "/api/v1/people/" <> bob_id <> "/sandbox"
  let of_admin = "/api/v1/people/" <> admin_id <> "/sandbox"
  let mark = log.mark(database)

  // A person asks neither about another nor by their own number.
  assert read(context, bob, of_admin).0 == 403
  assert read(context, bob, of_bob).0 == 403
  assert process.receive(asked, 0) == Error(Nil)

  company_people.appointed(database, admin_id, fn() {
    assert read(context, admin, of_bob).0 == 200
    assert process.receive(asked, 0) == Ok(bob_id)
    let nobody = read(context, admin, "/api/v1/people/nobody/sandbox")
    assert nobody.0 == 404
  })
  // The right is gone with the role, at the same session.
  assert read(context, admin, of_bob).0 == 403
  assert process.receive(asked, 0) == Error(Nil)
  let entries = log.named(log.after(database, mark), "sandbox.diagnostics")
  assert log.who(entries)
    == [
      #("sandbox.diagnostics", audit.Person(bob_id), None, audit.Denied),
      #("sandbox.diagnostics", audit.Person(bob_id), None, audit.Denied),
      #("sandbox.diagnostics", audit.Person(admin_id), None, audit.Allowed),
      // Nobody by that name, and then no right any more.
      #("sandbox.diagnostics", audit.Person(admin_id), None, audit.Denied),
      #("sandbox.diagnostics", audit.Person(admin_id), None, audit.Denied),
    ]
}

pub fn without_a_launcher_there_is_nothing_to_read_test() -> Nil {
  use database <- support.with_database
  let #(context, ann, _) =
    api_session_support.company(support.hub(database, None), "Ann")
  assert read(context, ann, "/api/v1/sandbox").0 == 409
}

fn read(context: Context, browser: Browser, path: String) -> #(Int, String) {
  let response =
    api_session_support.ask(browser, Get, path) |> router.handle(context)
  #(response.status, simulate.read_body(response))
}
