//// A descendant must not commit work on authority that ended before admission.

import autonomy_store
import delegation
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/option.{type Option, None, Some}
import hub/agent_support
import hub/api_session_support as browser
import hub/company_people
import hub/context.{type Context, Context, Conversations}
import hub/delegation_support as split
import hub/send_support
import hub/sql
import hub/stuck_support.{type Owner} as person
import hub/support
import hub/team_board_support as board
import pog
import sessions
import skill_hub
import storage
import wisp/simulate

const settings = "/api/v1/autonomy/delegation"

fn depth(owner: Owner, value: Int) -> Nil {
  assert browser.ask(owner.browser, http.Put, settings)
    |> browser.with_key(owner.browser.form_key)
    |> simulate.json_body(json.object([#("max_depth", json.int(value))]))
    |> support.send(owner.context, _)
    == #(204, "")
}

fn stop(owner: Owner, name: String, root: support.Turn) -> Nil {
  let path = "/api/v1/sessions/" <> name <> "/turns/" <> root.id <> "/stop"
  let request =
    browser.ask(owner.browser, http.Post, path)
    |> browser.with_key(owner.browser.form_key)
  assert support.send(owner.context, request).0 == 200
}

fn child(context: Context, root: support.Turn) -> #(String, String) {
  let work = split.part(support.fresh("Executor"), "")
  let #(_, attempt) = split.background(context, root, "executor", work)
  #(work.title, attempt)
}

fn before_open(context: Context, change: fn() -> Nil) -> Context {
  let conversations = context.conversations
  Context(
    ..context,
    conversations: Conversations(..conversations, open: fn(person, name, id) {
      change()
      conversations.open(person, name, id)
    }),
  )
}

pub fn stopping_root_before_nested_split_prevents_creation_test() -> Nil {
  use owner <- person.with_owner
  depth(owner, 2)
  let #(name, root) = person.chat(owner)
  let #(marker, _) = child(owner.context, root)
  let #(middle, _) = split.take(owner.context, marker)
  let work = split.part(support.fresh("Nested"), "")
  let context = before_open(owner.context, fn() { stop(owner, name, root) })
  let response = split.split(context, middle, [work])
  assert delegation.find(owner.context.database, middle.id, "split") == Ok(None)
  assert response == #(409, "{\"error\":\"turn_stopped\"}")
}

pub fn stopping_root_before_final_claim_admission_withholds_credentials_test() -> Nil {
  use owner <- person.with_owner
  use writer <- support.with_database
  use stop_db <- support.with_database
  let assert Some(provider) = owner.context.company
  let other =
    support.with_sandboxes(support.hub(stop_db, None))
    |> company_people.hub_of(provider)
  let other = person.Owner(..owner, context: other)
  depth(owner, 2)
  let #(name, root) = person.chat(owner)
  let #(_, attempt) = child(owner.context, root)
  let key = support.fresh("claim")
  let response =
    across_depth_lock(
      owner,
      writer,
      fn() { support.claim(owner.context, key) },
      fn() { stop(other, name, root) },
    )
  assert response == #(204, "")
  let assert Ok(sessions.Failed(_)) =
    sessions.read_turn(owner.context.database, attempt)
  assert support.claim(owner.context, key)
    == #(409, "{\"error\":\"turn_finished\"}")
}

pub fn revoking_ancestors_share_before_nested_split_prevents_creation_test() -> Nil {
  use owner <- person.with_owner
  use root, revoke <- with_shared_root(owner)
  let #(marker, _) = child(owner.context, root)
  let #(middle, _) = split.take(owner.context, marker)
  let work = split.part(support.fresh("Nested"), "")
  let response = split.split(before_open(owner.context, revoke), middle, [work])
  assert delegation.find(owner.context.database, middle.id, "split") == Ok(None)
  assert response == #(409, "{\"error\":\"turn_stopped\"}")
}

pub fn revoking_ancestors_share_before_final_claim_withholds_credentials_test() -> Nil {
  use owner <- person.with_owner
  use writer <- support.with_database
  use root, revoke <- with_shared_root(owner)
  let #(_, attempt) = child(owner.context, root)
  let key = support.fresh("claim")
  let response =
    across_depth_lock(
      owner,
      writer,
      fn() { support.claim(owner.context, key) },
      revoke,
    )
  assert response == #(204, "")
  assert sessions.read_turn(owner.context.database, attempt)
    == Ok(sessions.Failed("agent_not_available"))
  assert support.claim(owner.context, key)
    == #(409, "{\"error\":\"turn_finished\"}")
}

fn with_shared_root(
  owner: Owner,
  run: fn(support.Turn, fn() -> Nil) -> Nil,
) -> Nil {
  use publisher <- board.with_world
  depth(owner, 2)
  let scope = "team/" <> publisher.team
  let agent = support.fresh("ancestor")
  agent_support.publish(
    publisher.database,
    scope,
    agent,
    1,
    "tools: [sandbox, split_task]\n",
    "Lead.",
  )
  let share = fn(grant, seen) {
    let assert Ok(_) =
      skill_hub.change_access(
        skill_hub.postgres(publisher.database),
        scopes: [scope],
        scope:,
        name: agent,
        with: "personal/" <> owner.id,
        grant:,
        seen:,
        person: publisher.admin,
      )
    Nil
  }
  share(skill_hub.given, 0)
  let text = support.fresh("Shared ancestor")
  let name = support.fresh("chat")
  let request =
    support.post(
      "/api/v1/sessions/" <> name <> "/messages",
      "",
      support.fresh("r"),
      [
        #("text", json.string(text)),
        #("agent", json.string(scope <> "/" <> agent)),
      ],
    )
    |> browser.with_cookie(owner.browser.cookie)
    |> browser.with_key(owner.browser.form_key)
  let assert #(202, _) = support.send(owner.context, request)
  let #(root, _) = split.take(owner.context, text)
  run(root, fn() { share(skill_hub.not_given, 1) })
}

pub fn reopening_done_waits_for_the_delegation_limit_test() -> Nil {
  use owner <- person.with_owner
  use writer <- support.with_database
  depth(owner, 2)
  let #(_, root) = person.chat(owner)
  let #(marker, _) = child(owner.context, root)
  let #(middle, _) = split.take(owner.context, marker)
  let work = split.part(support.fresh("Nested"), "")
  let #(handle, attempt) =
    split.background(owner.context, middle, "nested", work)
  let #(worker, _) = split.take(owner.context, work.title)
  split.finish(owner.context, worker, "Nested result")
  let arguments =
    json.object([
      #("handle", json.string(handle)),
      #("attempt", json.string(attempt)),
      #("action", json.string("resume")),
    ])
  let key = support.fresh("resume")
  let done = process.new_subject()
  let assert Ok(early) = {
    use tx <- storage.transaction(writer, autonomy_store.NotStored)
    let assert Ok(Nil) = autonomy_store.set_delegation_depth(tx, owner.id, 1)
    process.spawn(fn() {
      let response =
        support.call(owner.context, middle, middle.token, "send", key, [
          #("call_id", json.string(key)),
          #("tool", json.string("control_executor")),
          #("arguments", json.string(json.to_string(arguments))),
        ])
      process.send(done, response)
    })
    Ok(before_unlock(tx, done, 200))
  }
  let assert Ok(response) = case early {
    Some(response) -> Ok(response)
    None -> process.receive(done, within: 2000)
  }
  assert early == None
  assert response.0 == 200
  assert send_support.content(response)
    == "not controlled: the delegation depth limit changed"
}

fn before_unlock(
  tx: pog.Connection,
  done: process.Subject(a),
  attempts: Int,
) -> Option(a) {
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows {
    [_, ..] -> None
    [] -> {
      assert attempts > 0 as "request neither finished nor waited for settings"
      case process.receive(done, within: 10) {
        Ok(response) -> Some(response)
        Error(Nil) -> before_unlock(tx, done, attempts - 1)
      }
    }
  }
}

fn across_depth_lock(
  owner: Owner,
  writer: pog.Connection,
  request: fn() -> #(Int, String),
  change: fn() -> Nil,
) -> #(Int, String) {
  let done = process.new_subject()
  let assert Ok(Nil) = {
    use tx <- storage.transaction(writer, autonomy_store.NotStored)
    let assert Ok(_) = autonomy_store.lock_delegation_depth(tx, owner.id)
    process.spawn(fn() { process.send(done, request()) })
    assert before_unlock(tx, done, 200) == None
    change()
    Ok(Nil)
  }
  let assert Ok(response) = process.receive(done, within: 2000)
  response
}
