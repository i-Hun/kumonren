import gleam/dynamic/decode
import gleam/http.{Get, Put}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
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
import wisp.{type Request}

const original = "Words of the others."

const revised = "Count the rows."

const creation = [
  #("description", "Reconciles invoices."),
  #("instructions", original),
]

fn with_owner(run: fn(Owner) -> Nil) -> Nil {
  use owner <- person.with_owner
  let context =
    Context(..owner.context, autonomy: autonomy.Full, approval_seconds: 600)
  run(Owner(..owner, context:))
}

fn scope(owner: Owner) -> String {
  "personal/" <> owner.id
}

fn published(owner: Owner) -> String {
  let name = support.fresh("s")
  skill_support.published_by_others(owner.context.database, scope(owner), name)
  name
}

fn outside_turn(owner: Owner) -> #(String, Turn) {
  let conversation = support.fresh("chat")
  let turn =
    person.say(
      owner,
      conversation,
      conversation <> history.outside_data_opening <> "Sample catalog.",
    )
  #(conversation, turn)
}

fn change(
  owner: Owner,
  turn: Turn,
  name: String,
  action: String,
  fields: List(#(String, String)),
) -> #(Int, String) {
  request_change(owner, turn, name, support.fresh("k"), action, fields)
}

fn request_change(
  owner: Owner,
  turn: Turn,
  name: String,
  key: String,
  action: String,
  fields: List(#(String, String)),
) -> #(Int, String) {
  let body =
    list.map([#("action", action), #("name", name), ..fields], fn(field) {
      #(field.0, json.string(field.1))
    })
  support.call(owner.context, turn, turn.token, "skills", key, body)
}

fn replacement(old: String, new: String) -> List(#(String, String)) {
  [#("old_text", old), #("new_text", new)]
}

fn owner_request(owner: Owner, request: Request) -> #(Int, String) {
  request
  |> browser.with_cookie(owner.browser.cookie)
  |> browser.with_key(owner.browser.form_key)
  |> support.send(owner.context, _)
}

fn active(owner: Owner, name: String) -> #(Int, List(String)) {
  let assert #(200, body) =
    owner_request(owner, skill_support.call(Get, "/" <> name, scope(owner)))
  let skill = {
    use version <- decode.field("version", decode.int)
    use files <- decode.field(
      "files",
      decode.list(decode.at(["text"], decode.string)),
    )
    decode.success(#(version, files))
  }
  let assert Ok(snapshot) = json.parse(body, skill)
  snapshot
}

fn restore(owner: Owner, name: String, version: Int) -> Nil {
  let assert Ok(moves) =
    json.parse(skill_history(owner, name), decode.at(["moves"], decode.int))
  let request =
    skill_support.call(Put, "/" <> name <> "/in-use", scope(owner))
    |> skill_support.with_json([
      #("version", json.int(version)),
      #("moves", json.int(moves)),
    ])
  let assert #(200, _) = owner_request(owner, request)
  Nil
}

fn skill_history(owner: Owner, name: String) -> String {
  let assert #(200, body) =
    owner_request(
      owner,
      skill_support.call(Get, "/" <> name <> "/history", scope(owner)),
    )
  body
}

fn held_without_changing(
  owner: Owner,
  name: String,
  action: String,
  fields: List(#(String, String)),
) -> Nil {
  let before = active(owner, name)
  let #(conversation, turn) = outside_turn(owner)
  let key = support.fresh("k")
  assert request_change(owner, turn, name, key, action, fields)
    == send_support.waiting
  assert active(owner, name) == before
  let card = question(owner, conversation, turn)
  assert support.text_of(card.arguments, "action") == action
  assert support.text_of(card.arguments, "name") == name
  assert active(owner, name) == before
}

fn question(
  owner: Owner,
  conversation: String,
  turn: Turn,
) -> send_support.Card {
  let assert #(200, _) = send_support.wait(owner.context, turn)
  let assert #(200, shown) =
    support.send(
      owner.context,
      browser.ask(owner.browser, Get, "/api/v1/sessions/" <> conversation),
    )
  let assert [card] = send_support.cards_of(shown)
  card
}

pub fn ask_me_holds_a_personal_skill_patch_after_outside_data_test() -> Nil {
  use owner <- with_owner
  let name = published(owner)
  person.ask_about(owner, person_autonomy.Skill)
  held_without_changing(owner, name, "patch", replacement(original, revised))
}

pub fn ask_me_holds_a_personal_skill_undo_after_outside_data_test() -> Nil {
  use owner <- with_owner
  let name = published(owner)
  person.allow(owner, person_autonomy.Skill)
  let #(_, first) = person.chat(owner)
  let assert #(200, _) =
    change(owner, first, name, "patch", replacement(original, revised))
  assert active(owner, name)
    == #(2, [skill_support.instructions(name, revised)])
  turns.finish(owner.context, first, "Updated.")

  person.ask_about(owner, person_autonomy.Skill)
  let #(conversation, turn) = outside_turn(owner)
  let key = support.fresh("k")
  let undo = fn(turn) { request_change(owner, turn, name, key, "undo", []) }
  assert undo(turn) == send_support.waiting
  assert active(owner, name).0 == 2
  let card = question(owner, conversation, turn)
  let field = fn(name) {
    json.parse(card.arguments, decode.at([name], decode.int))
  }
  assert field("version") == Ok(2)
  assert field("moves") == Ok(2)
  assert field("destination") == Ok(1)
  assert !string.contains(card.arguments, "resource_id")
  let approval =
    send_support.answer_request(conversation, turn.id, card, "approve")
  let assert #(200, _) = owner_request(owner, approval)
  let #(resumed, _) = turns.take(owner.context, conversation)
  assert resumed.id == turn.id
  let assert #(200, _) = undo(resumed)
  assert active(owner, name)
    == #(1, [skill_support.instructions(name, original)])
}

pub fn an_autonomous_patch_after_outside_data_is_in_the_owners_history_test() -> Nil {
  use owner <- with_owner
  let name = published(owner)
  person.allow(owner, person_autonomy.Skill)
  let #(conversation, turn) = outside_turn(owner)
  let assert Ok(session) =
    owner.context.conversations.find(owner.id, conversation)
  let let_agent_patch = fn(old, new) {
    change(owner, turn, name, "patch", replacement(old, new))
  }
  let prior = active(owner, name)
  assert let_agent_patch(original, revised).0 == 200
  assert active(owner, name)
    == #(2, [skill_support.instructions(name, revised)])

  let assert [#(Some(before), after, recorded_in, outside)] =
    agent_changes(owner, name)
  assert #(before, after, recorded_in, outside) == #(prior.0, 2, session, True)

  // A later change must not turn restoring this history entry into a one-step undo.
  assert let_agent_patch(revised, "Count the columns.").0 == 200
  assert let_agent_patch("Count the columns.", "Count the sheets.").0 == 200
  assert active(owner, name)
    == #(4, [skill_support.instructions(name, "Count the sheets.")])
  restore(owner, name, before)
  assert active(owner, name) == prior
}

fn agent_changes(
  owner: Owner,
  name: String,
) -> List(#(Option(Int), Int, String, Bool)) {
  let entry = {
    use before <- decode.field("before", decode.optional(decode.int))
    use after <- decode.field("after", decode.int)
    use conversation <- decode.field("conversation", decode.string)
    use outside <- decode.field("outside", decode.bool)
    decode.success(#(before, after, conversation, outside))
  }
  let assert Ok(changes) =
    json.parse(
      skill_history(owner, name),
      decode.at(["agent_changes"], decode.list(entry)),
    )
  changes
}

pub fn clean_agent_creation_and_undo_are_recorded_with_exact_versions_test() -> Nil {
  use owner <- with_owner
  let name = support.fresh("s")
  let #(conversation, turn) = person.chat(owner)
  let assert Ok(session) =
    owner.context.conversations.find(owner.id, conversation)
  let assert #(200, _) = change(owner, turn, name, "create", creation)
  let first = active(owner, name)
  assert agent_changes(owner, name) == [#(None, 1, session, False)]
  let assert #(200, _) =
    change(owner, turn, name, "patch", replacement(original, revised))
  let assert #(200, _) = change(owner, turn, name, "undo", [])
  assert active(owner, name) == first
  assert agent_changes(owner, name)
    == [
      #(Some(2), 1, session, False),
      #(Some(1), 2, session, False),
      #(None, 1, session, False),
    ]
}

pub fn a_committed_patch_has_one_history_event_and_replays_its_exact_result_test() -> Nil {
  use owner <- with_owner
  let name = published(owner)
  let #(conversation, turn) = person.chat(owner)
  let assert Ok(session) =
    owner.context.conversations.find(owner.id, conversation)
  let key = support.fresh("k")
  let fields = replacement(original, revised)
  let first = request_change(owner, turn, name, key, "patch", fields)
  assert first.0 == 200
  assert request_change(owner, turn, name, key, "patch", fields) == first
  let different =
    request_change(
      owner,
      turn,
      name,
      key,
      "patch",
      replacement(original, "Count the columns."),
    )
  assert string.contains(
    support.text_of(different.1, "content"),
    "other arguments",
  )
  assert active(owner, name)
    == #(2, [skill_support.instructions(name, revised)])
  assert agent_changes(owner, name) == [#(Some(1), 2, session, False)]
}

pub fn an_approved_patch_applies_only_the_given_change_and_only_once_test() -> Nil {
  use owner <- with_owner
  let name = published(owner)
  person.ask_about(owner, person_autonomy.Skill)
  let #(conversation, turn) = outside_turn(owner)
  let key = support.fresh("k")
  let fields = replacement(original, revised)
  assert request_change(owner, turn, name, key, "patch", fields)
    == send_support.waiting
  let card = question(owner, conversation, turn)
  let approval =
    send_support.answer_request(conversation, turn.id, card, "approve")
  let assert #(200, _) = owner_request(owner, approval)
  let #(resumed, _) = turns.take(owner.context, conversation)
  assert resumed.id == turn.id
  let changed_request =
    request_change(
      owner,
      resumed,
      name,
      key,
      "patch",
      replacement(original, "Count the columns."),
    )
  assert support.text_of(changed_request.1, "content")
    |> string.contains("other arguments")
  assert active(owner, name)
    == #(1, [skill_support.instructions(name, original)])
  let saved = request_change(owner, resumed, name, key, "patch", fields)
  assert saved.0 == 200
  assert active(owner, name)
    == #(2, [skill_support.instructions(name, revised)])
  assert request_change(owner, resumed, name, key, "patch", fields) == saved
  let assert [#(Some(1), 2, _, True)] = agent_changes(owner, name)
  Nil
}

pub fn a_held_patch_does_not_follow_a_later_production_move_test() -> Nil {
  use owner <- with_owner
  let name = published(owner)
  let #(_, lead) = person.chat(owner)
  let assert #(200, _) =
    change(owner, lead, name, "patch", replacement(original, revised))
  turns.finish(owner.context, lead, "Updated.")

  person.ask_about(owner, person_autonomy.Skill)
  let #(conversation, turn) = outside_turn(owner)
  let key = support.fresh("k")
  let fields = replacement(revised, "Count the columns.")
  assert request_change(owner, turn, name, key, "patch", fields)
    == send_support.waiting
  let card = question(owner, conversation, turn)
  // Even if the same version comes back, its move is no longer the one seen.
  restore(owner, name, 1)
  restore(owner, name, 2)
  let before = active(owner, name)
  let approval =
    send_support.answer_request(conversation, turn.id, card, "approve")
  let assert #(200, _) = owner_request(owner, approval)
  let #(resumed, _) = turns.take(owner.context, conversation)
  assert resumed.id == turn.id
  let #(status, body) =
    request_change(owner, resumed, name, key, "patch", fields)
  assert status == 422
  assert support.text_of(body, "error") == "edited meanwhile"
  assert active(owner, name) == before
}
