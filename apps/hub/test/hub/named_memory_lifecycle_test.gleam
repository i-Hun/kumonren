//// A named record belongs to its owner, never the semantic provider.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Delete, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history.{ModelReply, Said, ToolCall, ToolResult}
import hub/agent_support
import hub/company_people
import hub/context.{Context}
import hub/hindsight_stub
import hub/named_memory_support as named
import hub/question_support
import hub/send_support
import hub/support
import memory
import memory_erasure
import people
import storage

pub fn a_named_agent_does_not_use_or_populate_the_personal_provider_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = named.publish(context)
  let query = string.replace(support.fresh("pinetree"), "-", "")
  let private = query <> " named fact"
  let default = query <> " default fact"
  let #(turn, _) = named.start(context, Some(name))
  question_support.person_is_asked(context, turn)
  let named_id = named.remember(context, turn, private)
  let default_id = support.fresh("record")
  let assert Ok(memory.Applied) =
    memory.add(
      memory.postgres(database),
      person: "local",
      record_id: default_id,
      text: default,
    )

  let seen = process.new_subject()
  let bank = "/v1/default/banks/kumonren-personal"
  let url =
    hindsight_stub.serve(fn(_, path, body) {
      process.send(seen, #(path, body))
      #(200, hindsight_stub.taken([named_id, default_id]))
    })
  let engine =
    memory.hindsight_personal(
      url:,
      key: string.repeat("h", 32),
      timeout_ms: 2000,
    )
  let context = Context(..context, memory_engine: Some(engine))
  let assert Ok(Some(_)) = memory.rebuild_index(database, engine)
  let rebuilt = requests(seen)
  assert list.any(rebuilt, fn(request) { string.contains(request.1, default) })
  assert !list.any(rebuilt, fn(request) {
    string.contains(request.1, private) || string.contains(request.1, named_id)
  })

  let corrected = private <> " corrected"
  assert named.api(context, Put, "/memories/" <> named_id, [
      #("text", json.string(corrected)),
    ]).0
    == 200
  assert memory.correct(
      memory.postgres(database),
      "local",
      None,
      record_id: default_id,
      text: default <> " updated",
    )
    == Ok(Nil)
  let assert Ok(memory.Updated([])) = memory.update_index(database, engine)
  let assert [#(indexed, body)] = requests(seen)
  assert indexed == bank <> "/memories"
  assert string.contains(body, default <> " updated")
  assert !string.contains(body, named_id)
  assert !string.contains(body, private)

  let query = query <> " " <> support.fresh("secret-term")
  let found = named.call(context, turn, "recall", "query", query)
  assert string.contains(found, corrected)
  assert !string.contains(found, default)
  assert requests(seen) == []
  named.finish(context, turn)

  let #(base, _) = named.start(context, None)
  let found = named.call(context, base, "recall", "query", query)
  assert string.contains(found, default)
  assert !string.contains(found, private)
  let assert [#(path, _)] = requests(seen)
  assert path == bank <> "/memories/recall"
  let assert Ok(Nil) = memory.forget_index(database)
  let found = named.call(context, base, "recall", "query", query)
  assert string.contains(found, default)
  assert !string.contains(found, private)
  assert requests(seen) == []
  named.finish(context, base)
}

pub fn approved_named_memory_can_be_exported_deleted_and_erased_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let team = company_people.team_of(database, admin, people.local_user.id)
  let context = Context(..support.hub(database, None), approval_seconds: 600)
  support.drain(context)
  let name = named.publish(context)
  let session = support.fresh("named-approval")
  let question = support.fresh("question")
  let assert #(202, _) =
    agent_support.say(context, session, question, "person/local/" <> name)
  let #(turn, _) = agent_support.claimed(context, question)
  question_support.person_is_asked(context, turn)
  list.each(
    [
      Said(ModelReply("", "", [ToolCall("outside", "bash", "{}")])),
      Said(ToolResult("outside", "external data", None)),
    ],
    fn(event) {
      let assert Ok(_) =
        history.record_event(
          context.history,
          turn_id: turn.id,
          request_key: support.fresh("event"),
          event:,
        )
    },
  )
  let private = support.fresh("approval")
  assert named.tool_call(context, turn, "remember", "text", private)
    == send_support.waiting
  assert !string.contains(named.api(context, Get, "/memories", []).1, private)
  let assert #(200, _) = send_support.wait(context, turn)
  let assert [card] = send_support.cards(context, session)
  let assert #(200, _) =
    send_support.answer(context, session, turn.id, card, "approve")
  let #(resumed, _) = agent_support.claimed(context, question)
  assert resumed.id == turn.id
  let id = named.remember(context, resumed, private)
  assert named.remember(context, resumed, private) == id
  let assert #(200, export) = named.api(context, Get, "/memories", [])
  let entry = {
    use record_id <- decode.field("id", decode.string)
    use agent <- decode.optional_field("agent", "", decode.string)
    decode.success(#(record_id, agent))
  }
  let assert Ok(records) =
    json.parse(export, decode.at(["memories"], decode.list(entry)))
  assert list.filter(records, fn(record) { record.0 == id })
    == [#(id, "person/local/" <> name)]

  let path = "/memories/" <> id
  assert named.api(context, Post, path <> "/share", [
      #("team", json.string(team)),
    ]).0
    == 404
  let corrected = support.fresh("corrected")
  assert named.api(context, Put, path, [#("text", json.string(corrected))]).0
    == 200
  let found = named.call(context, resumed, "recall", "query", corrected)
  assert string.contains(found, corrected)
  assert !string.contains(found, private)
  let erased = {
    use tx <- storage.transaction(database, on_failure: fn(failure) { failure })
    memory_erasure.erase(tx, memory_erasure.OfTurns([resumed.id]))
  }
  assert erased == Ok([id])
  assert !string.contains(named.api(context, Get, "/memories", []).1, id)
  named.finish(context, resumed)

  let #(turn, _) = named.start(context, Some(name))
  question_support.person_is_asked(context, turn)
  let id = named.remember(context, turn, private)
  assert named.api(context, Delete, "/memories/" <> id, []).0 == 200
  assert named.call(context, turn, "remember", "text", private)
    == "not remembered again: the person deleted it"
  assert named.call(context, turn, "recall", "query", private)
    == "nothing found"
  named.finish(context, turn)
}

fn requests(
  seen: process.Subject(#(String, String)),
) -> List(#(String, String)) {
  case process.receive(seen, within: 0) {
    Ok(value) -> [value, ..requests(seen)]
    Error(Nil) -> []
  }
}
