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

/// An answer with a word of another shape is not passed on in part.
pub fn an_answer_of_another_shape_is_passed_on_to_nobody_test() -> Nil {
  use database <- support.with_database
  let #(context, ann, _) =
    api_session_support.company(support.hub(database, None), "Ann")
  use context, _ <- launcher.with_launcher(context, launcher.talkative)
  let #(status, body) = read(context, ann, "/api/v1/sandbox")
  assert status == 503
  assert !string.contains(body, launcher.marker)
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
