import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/access
import hub/delegation_support as turns
import hub/operator.{Restored}
import hub/support
import people
import session_machines

pub fn restoring_without_rights_also_forgets_the_selected_machine_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let owner = people.local_user.id
  let name = support.fresh("chat")
  let assert #(202, _) = support.message(context, name, name)
  let assert Ok(session) = access.existing_conversation(context, owner, name)
  let assert Ok(#(id, secret)) = session_machines.register(database, owner, "")
  let assert Ok(Nil) = session_machines.select(database, owner, session, id)
  let poll = fn() {
    let request = support.post("/api/v1/machine/claim", secret, "k", [])
    support.send(context, request)
  }
  assert poll().0 == 204
  let #(_, before) = turns.take(context, name)
  assert list.contains(turns.tools(before), "machine_command")

  let assert Ok(_) = operator.run(database, Restored(None))
  assert poll().0 == 401
  assert session_machines.selected(database, owner, session) == Ok(False)
  let assert Ok(report) = operator.run(database, Restored(None))
  assert string.contains(report, "machine credentials: 0 revoked")

  let text = support.fresh("after")
  let next =
    support.post(
      "/api/v1/sessions/" <> name <> "/messages",
      support.access_token,
      "again",
      [#("text", json.string(text))],
    )
  let assert #(202, _) = support.send(context, next)
  let #(turn, after) = turns.take(context, text)
  assert !list.contains(turns.tools(after), "machine_command")
  turns.finish(context, turn, "done")
}
