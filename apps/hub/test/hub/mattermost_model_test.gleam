//// Choice in the direct channel, with a synthetic bot and engine.

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context
import hub/mattermost_support.{type Hub, type Person} as mm
import hub/support
import mattermost
import sessions
import usage

fn refused(hub: Hub, person: Person, text: String) -> String {
  let post = mm.post(person, text)
  let entries = mm.entries(hub, person)
  let assert Ok(Some(before)) =
    usage.budget(hub.database, context.account, context.period)
  mm.pass(hub, person, [post])
  let assert [reply] = mm.said(hub, person)
  assert mattermost.is_handled(hub.store, post.id) == Ok(True)
  mm.pass(hub, person, [post])
  assert mm.said(hub, person) == []
  assert mm.entries(hub, person) == entries
  assert usage.budget(hub.database, context.account, context.period)
    == Ok(Some(before))
  reply
}

pub fn a_named_model_has_to_be_offered_test() -> Nil {
  use single <- mm.hub
  let hub = mm.with_models(single)
  let person = mm.linked(hub)
  assert string.contains(
    refused(hub, person, "model: unknown\nHi"),
    "unavailable",
  )
  let id = mm.session(hub, person)
  assert sessions.session_model(hub.database, session_id: id) == Ok(None)
  // A post that names none takes the first model.
  let text = support.fresh("question")
  mm.pass(hub, person, [mm.post(person, text)])
  assert sessions.session_model(hub.database, session_id: id)
    == Ok(Some(support.model))
  let #(key, body) = support.claim_until(hub.context, text, 100)
  assert support.text_of(body, "model") == support.model
  mm.finish(
    hub,
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      key,
    ),
  )
  mm.pass(hub, person, [])
  let assert [reply] = mm.said(hub, person)
  assert string.contains(reply, "the answer")
}

pub fn the_choice_reaches_the_engine_but_not_the_message_test() -> Nil {
  use single <- mm.hub
  let hub = mm.with_models(single)
  let person = mm.linked(hub)
  let text = support.fresh("question") <> "\nmodel: prose"
  mm.pass(hub, person, [mm.post(person, "model: studio\r\n" <> text)])
  let assert [entry] = mm.entries(hub, person)
  assert entry.text == text
  let #(key, body) = support.claim_until(hub.context, text, 100)
  assert support.text_of(body, "model") == "studio"
  assert support.text_of(body, "model_profile") == "guided"
  mm.finish(
    hub,
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      key,
    ),
  )
}

pub fn a_bound_channel_can_continue_but_never_switch_or_fall_back_test() -> Nil {
  use single <- mm.hub
  let hub = mm.with_models(single)
  let person = mm.linked(hub)
  mm.pass(hub, person, [mm.post(person, "model: studio\nFirst")])
  let id = mm.session(hub, person)
  assert sessions.session_model(hub.database, session_id: id)
    == Ok(Some("studio"))
  let changed = refused(hub, person, "model: " <> support.model <> "\nSwitch")
  assert string.contains(changed, "cannot change")
  assert string.contains(refused(single, person, "Continue"), "unavailable")
  mm.pass(hub, person, [mm.post(person, "model: studio\n  Second\n")])
  mm.pass(hub, person, [mm.post(person, "Third\nmodel: other")])
  mm.pass(hub, person, [mm.post(person, "model: studio")])
  mm.pass(hub, person, [mm.post(person, "model: a scale drawing\nExplain")])
  assert list.map(mm.entries(hub, person), fn(entry) { entry.text })
    == [
      "First",
      "  Second\n",
      "Third\nmodel: other",
      "model: studio",
      "model: a scale drawing\nExplain",
    ]
  assert sessions.session_model(hub.database, session_id: id)
    == Ok(Some("studio"))
  support.drain(hub.context)
}

pub fn a_single_model_is_implicit_but_an_explicit_name_is_checked_test() -> Nil {
  use hub <- mm.hub
  let person = mm.linked(hub)
  assert string.contains(
    refused(hub, person, "model: unknown\nHi"),
    "unavailable",
  )
  mm.pass(hub, person, [mm.post(person, "Hi")])
  let id = mm.session(hub, person)
  assert sessions.session_model(hub.database, session_id: id)
    == Ok(Some(support.model))
  let assert [entry] = mm.entries(hub, person)
  assert entry.text == "Hi"
  support.drain(hub.context)
}
