//// Undoing the first agent release leaves its history intact and only affects
//// that release, archive revision, resource identity and personal scope.

import gleam/dynamic/decode
import gleam/http.{Get, Put}
import gleam/http/request
import gleam/json
import history
import hub/api_session_support as browser
import hub/autonomy
import hub/context.{Context}
import hub/delegation_support as turns
import hub/send_support
import hub/skill_support
import hub/stuck_support.{type Owner, Owner} as person
import hub/support.{type Turn}
import person_autonomy
import registry
import storage
import wisp.{type Request}

fn with_owner(run: fn(Owner) -> Nil) -> Nil {
  use owner <- person.with_owner
  run(
    Owner(..owner, context: Context(..owner.context, autonomy: autonomy.Full)),
  )
}

fn scope(owner: Owner) -> String {
  "personal/" <> owner.id
}

fn agent_created(owner: Owner) -> #(String, Turn) {
  let name = support.fresh("s")
  #(name, agent_create(owner, name))
}

fn agent_create(owner: Owner, name: String) -> Turn {
  let #(_, turn) = person.chat(owner)
  let assert #(200, _) =
    support.call(owner.context, turn, turn.token, "skills", support.fresh("k"), [
      #("action", json.string("create")),
      #("name", json.string(name)),
      #("description", json.string("Reconciles invoices.")),
      #("instructions", json.string("Read the sample table.")),
    ])
  turn
}

fn signed(owner: Owner, request: Request) -> #(Int, String) {
  request
  |> browser.with_cookie(owner.browser.cookie)
  |> browser.with_key(owner.browser.form_key)
  |> support.send(owner.context, _)
}

fn read(owner: Owner, name: String) -> #(Int, String) {
  signed(owner, skill_support.call(Get, "/" <> name, scope(owner)))
}

fn snapshot(
  owner: Owner,
  name: String,
) -> #(Int, Int, String, List(#(Int, Bool))) {
  let assert #(200, body) =
    signed(
      owner,
      skill_support.call(Get, "/" <> name <> "/history", scope(owner)),
    )
  let record = {
    use version <- decode.field("after", decode.int)
    use can_archive <- decode.field("can_archive", decode.bool)
    decode.success(#(version, can_archive))
  }
  let decoder = {
    use moves <- decode.field("moves", decode.int)
    use revision <- decode.field("archive_revision", decode.int)
    use resource <- decode.field("resource_id", decode.string)
    use changes <- decode.field("agent_changes", decode.list(record))
    decode.success(#(moves, revision, resource, changes))
  }
  let assert Ok(found) = json.parse(body, decoder)
  found
}

fn archive(
  owner: Owner,
  scope: String,
  name: String,
  version: Int,
  moves: Int,
  revision: Int,
  resource: String,
) -> Int {
  skill_support.call(Put, "/" <> name <> "/history/archive-creation", scope)
  |> skill_support.with_json([
    #("version", json.int(version)),
    #("moves", json.int(moves)),
    #("archive_revision", json.int(revision)),
    #("resource_id", json.string(resource)),
  ])
  |> signed(owner, _)
  |> fn(response) { response.0 }
}

fn restore(owner: Owner, name: String) -> Nil {
  let assert #(204, _) =
    support.post(
      "/api/v1/skill-curator/archive/" <> name <> "/restore",
      "",
      support.fresh("k"),
      [],
    )
    |> request.set_query([#("scope", scope(owner))])
    |> signed(owner, _)
  Nil
}

pub fn archiving_creation_preserves_history_and_a_restore_changes_the_revision_test() -> Nil {
  use owner <- with_owner
  let #(name, _) = agent_created(owner)
  let before = read(owner, name)
  let assert #(1, revision, resource, [#(1, True)]) = snapshot(owner, name)
  let archive = archive(owner, scope(owner), name, 1, 1, _, resource)
  assert archive(revision) == 200
  assert snapshot(owner, name) == #(1, revision + 1, resource, [#(1, False)])
  assert read(owner, name).0 == 404
  restore(owner, name)
  assert snapshot(owner, name) == #(1, revision + 2, resource, [#(1, True)])
  assert archive(revision) == 409
  assert read(owner, name) == before
  assert archive(revision + 2) == 200
}

pub fn archiving_creation_refuses_wrong_scope_version_or_production_move_test() -> Nil {
  use owner <- with_owner
  let #(name, turn) = agent_created(owner)
  let before = read(owner, name)
  let #(_, revision, resource, _) = snapshot(owner, name)
  assert archive(owner, "personal/another", name, 1, 1, revision, resource)
    == 403
  assert archive(owner, scope(owner), name, 2, 1, revision, resource) == 409
  assert archive(owner, scope(owner), name, 1, 2, revision, resource) == 409
  let assert #(200, _) =
    support.call(owner.context, turn, turn.token, "skills", support.fresh("k"), [
      #("action", json.string("patch")),
      #("name", json.string(name)),
      #("old_text", json.string("Read the sample table.")),
      #("new_text", json.string("Count the sample rows.")),
    ])
  assert archive(owner, scope(owner), name, 1, 1, revision, resource) == 409
  let assert #(200, _) =
    signed(
      owner,
      skill_support.call(Put, "/" <> name <> "/in-use", scope(owner))
        |> skill_support.with_json([
          #("version", json.int(1)),
          #("moves", json.int(2)),
        ]),
    )
  assert archive(owner, scope(owner), name, 1, 3, revision, resource) == 409
  assert read(owner, name) == before
}

pub fn a_new_resource_under_the_same_name_does_not_inherit_agent_history_test() -> Nil {
  use owner <- with_owner
  let #(name, _) = agent_created(owner)
  let assert #(1, revision, erased, [#(1, True)]) = snapshot(owner, name)
  erase(owner)
  skill_support.published_by_others(owner.context.database, scope(owner), name)
  let assert #(1, _, manual, []) = snapshot(owner, name)
  assert manual != erased
  assert archive(owner, scope(owner), name, 1, 1, revision, manual) == 409
  erase(owner)
  let _ = agent_create(owner, name)
  let assert #(1, revision_again, created, [#(1, True)]) = snapshot(owner, name)
  assert revision_again == revision
  assert archive(owner, scope(owner), name, 1, 1, revision, erased) == 409
  assert read(owner, name).0 == 200
  assert archive(owner, scope(owner), name, 1, 1, revision, created) == 200
}

pub fn history_restores_only_the_resource_and_move_that_were_seen_test() -> Nil {
  use owner <- with_owner
  let #(name, first) = agent_created(owner)
  patch_sample(owner, name, first)
  let #(moves, _, previous, _) = snapshot(owner, name)
  erase(owner)
  patch_sample(owner, name, agent_create(owner, name))
  let assert #(2, _, current, _) = snapshot(owner, name)
  let active = read(owner, name)
  let restore = fn(resource, seen) {
    signed(
      owner,
      skill_support.call(Put, "/" <> name <> "/in-use", scope(owner))
        |> skill_support.with_json([
          #("version", json.int(1)),
          #("moves", json.int(seen)),
          #("resource_id", json.string(resource)),
        ]),
    ).0
  }
  assert restore(previous, moves) == 409
  assert restore(current, moves - 1) == 409
  assert read(owner, name) == active
  assert restore(current, moves) == 200
  let assert #(200, body) = read(owner, name)
  assert json.parse(body, decode.field("version", decode.int, decode.success))
    == Ok(1)
}

pub fn a_held_patch_does_not_follow_an_obsolete_resource_identity_test() -> Nil {
  obsolete_approval("patch", [
    #("old_text", json.string("Count the sample rows.")),
    #("new_text", json.string("List the column names.")),
  ])
}

pub fn a_held_undo_does_not_follow_an_obsolete_resource_identity_test() -> Nil {
  obsolete_approval("undo", [])
}

fn obsolete_approval(
  action: String,
  fields: List(#(String, json.Json)),
) -> Nil {
  use owner <- with_owner
  let #(name, first) = agent_created(owner)
  patch_sample(owner, name, first)
  turns.finish(owner.context, first, "Updated.")
  person.ask_about(owner, person_autonomy.Skill)
  let conversation = support.fresh("chat")
  let turn =
    person.say(
      owner,
      conversation,
      conversation <> history.outside_data_opening <> "Sample catalog.",
    )
  let key = support.fresh("k")
  let change = fn(turn: Turn) {
    support.call(owner.context, turn, turn.token, "skills", key, [
      #("action", json.string(action)),
      #("name", json.string(name)),
      ..fields
    ])
  }
  assert change(turn) == send_support.waiting
  let assert #(200, _) = send_support.wait(owner.context, turn)
  let assert #(200, shown) =
    support.send(
      owner.context,
      browser.ask(owner.browser, Get, "/api/v1/sessions/" <> conversation),
    )
  let assert [card] = send_support.cards_of(shown)
  erase(owner)
  person.allow(owner, person_autonomy.Skill)
  let second = agent_create(owner, name)
  patch_sample(owner, name, second)
  turns.finish(owner.context, second, "Updated.")
  let active = read(owner, name)
  let assert #(200, _) =
    signed(
      owner,
      send_support.answer_request(conversation, turn.id, card, "approve"),
    )
  let #(resumed, _) = turns.take(owner.context, conversation)
  assert resumed.id == turn.id
  let assert #(422, body) = change(resumed)
  assert support.text_of(body, "error") == "edited meanwhile"
  assert read(owner, name) == active
}

fn patch_sample(owner: Owner, name: String, turn: Turn) -> Nil {
  let assert #(200, _) =
    support.call(owner.context, turn, turn.token, "skills", support.fresh("k"), [
      #("action", json.string("patch")),
      #("name", json.string(name)),
      #("old_text", json.string("Read the sample table.")),
      #("new_text", json.string("Count the sample rows.")),
    ])
  Nil
}

fn erase(owner: Owner) -> Nil {
  let assert Ok(_) = {
    use tx <- storage.transaction(owner.context.database, fn(failure) {
      failure
    })
    registry.erase_scope(tx, scope(owner))
  }
  Nil
}
