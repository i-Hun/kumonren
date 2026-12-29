//// The conversation commands over the web API and in a chat channel.

import files
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option
import gleam/string
import hub/context.{type Context}
import hub/file_api
import hub/mattermost_support.{type Hub, type Person} as mm
import hub/support
import mattermost
import sessions

fn path(id: String) -> String {
  "/api/v1/sessions/" <> id
}

fn command(
  context: Context,
  id: String,
  name: String,
  key: String,
) -> #(Int, String) {
  support.post(path(id) <> "/" <> name, support.access_token, key, [])
  |> support.send(context, _)
}

fn send(context: Context, id: String, text: String) -> #(Int, String) {
  support.post(path(id) <> "/messages", support.access_token, text, [
    #("text", json.string(text)),
  ])
  |> support.send(context, _)
}

fn answer(context: Context, text: String) -> Nil {
  let #(_, body) = support.claim_until(context, text, 1000)
  let assert Ok(sessions.Completed) =
    sessions.complete_turn(
      context.turns,
      turn_id: support.text_of(body, "turn_id"),
      claim_number: 1,
      answer: "{\"text\":\"the answer\"}",
      private_draft: "",
    )
  Nil
}

fn undone(context: Context, id: String) -> List(#(String, Bool)) {
  let message = {
    use text <- decode.field("text", decode.string)
    use undone <- decode.field("undone", decode.bool)
    decode.success(#(text, undone))
  }
  let assert #(200, body) = support.read(context, id)
  let assert Ok(messages) =
    json.parse(body, decode.at(["messages"], decode.list(message)))
  messages
}

pub fn the_web_takes_back_asks_again_and_compacts_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, option.None)
  support.drain(context)
  let id = support.fresh("commands")
  let first = support.fresh("first")
  let second = support.fresh("second")
  assert command(context, id, "undo", "k0")
    == #(409, "{\"error\":\"nothing_to_undo\"}")
  assert command(context, id, "compact", "k3")
    == #(409, "{\"error\":\"nothing_to_compact\"}")
  let assert #(202, _) = send(context, id, first)
  assert command(context, id, "undo", "k1")
    == #(409, "{\"error\":\"turn_running\"}")
  answer(context, first)

  let assert #(202, _) = command(context, id, "retry", "k2")
  // The same key asks once.
  let assert #(202, _) = command(context, id, "retry", "k2")
  assert undone(context, id) == [#(first, True), #(first, False)]
  answer(context, first)

  let assert #(202, _) = send(context, id, second)
  answer(context, second)
  assert command(context, id, "compact", "k4").0 == 202

  let taken = #(200, "{\"text\":\"" <> second <> "\",\"files\":[]}")
  assert command(context, id, "undo", "k5") == taken
  assert command(context, id, "undo", "k5") == taken
  assert undone(context, id)
    == [#(first, True), #(first, False), #(second, True)]
  assert command(context, id, "undo", "").0 == 422

  // The lines of attached files are not words of the person.
  let filed = support.fresh("filed")
  let assert #(202, _) =
    support.post(path(id) <> "/messages", support.access_token, filed, [
      #("text", json.string(filed <> "\n[attached file 0: a.txt, 1 bytes]")),
    ])
    |> support.send(context, _)
  answer(context, filed <> "\n[attached file 0: a.txt, 1 bytes]")
  assert command(context, id, "undo", "k6")
    == #(200, "{\"text\":\"" <> filed <> "\",\"files\":[]}")
}

fn attach(context: Context, session_id: String, name: String) -> files.File {
  let assert Ok(file) =
    files.attach(
      context.database,
      context.bucket,
      session_id:,
      person_id: "local",
      name:,
      content: <<"content">>,
    )
  file
}

pub fn an_undo_brings_the_attached_files_back_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, option.None)
  support.drain(context)
  let id = support.fresh("files")
  let text = support.fresh("filed")
  let sent = attach(context, id, "sent.txt")
  let _ = attach(context, id, "not sent.txt")
  let assert #(202, _) =
    support.post(path(id) <> "/messages", support.access_token, text, [
      #("text", json.string(text)),
      #("files", json.array([sent.id], json.string)),
    ])
    |> support.send(context, _)
  answer(context, file_api.with_files(text, [sent]))

  let #(status, body) = command(context, id, "undo", "k1")
  assert status == 200
  assert json.parse(body, {
      use files <- decode.field(
        "files",
        decode.list(decode.at(["id"], decode.string)),
      )
      decode.success(files)
    })
    == Ok([sent.id])
}

fn say(hub: Hub, person: Person, post: mattermost.Post) -> String {
  mm.pass(hub, person, [post])
  string.join(mm.said(hub, person), "\n")
}

fn texts(hub: Hub, person: Person) -> List(#(String, Bool)) {
  list.map(mm.entries(hub, person), fn(entry) { #(entry.text, entry.undone) })
}

pub fn a_chat_takes_the_same_commands_test() -> Nil {
  use hub <- mm.hub
  let person = mm.linked(hub)
  let help = say(hub, person, mm.post(person, "help"))
  assert list.all(["stop", "retry", "undo", "compact", "help"], fn(name) {
    string.contains(help, name <> ":")
  })
  assert say(hub, person, mm.post(person, "undo"))
    == "There is nothing to take back."

  let question = support.fresh("question")
  let other = support.fresh("status")
  let _ = say(hub, person, mm.post(person, question))
  answer(hub.context, question)
  let _ = say(hub, person, mm.post(person, other))
  answer(hub.context, other)

  assert string.contains(
    say(hub, person, mm.post(person, "compact")),
    "if that makes it shorter",
  )
  // With a file the word is a caption and takes nothing back.
  let captioned = mm.post(person, "undo")
  let file = mattermost.File("f1", "notes.txt", 1)
  let _ = say(hub, person, mattermost.Post(..captioned, files: [file]))
  assert list.all(texts(hub, person), fn(entry) { !entry.1 })

  let undo = mm.post(person, "undo")
  assert string.contains(say(hub, person, undo), other)
  // A second delivery of the post takes nothing more.
  let _ = say(hub, person, undo)
  assert texts(hub, person) == [#(question, False), #(other, True)]

  let _ = say(hub, person, mm.post(person, "retry"))
  answer(hub.context, question)
  assert texts(hub, person)
    == [#(question, True), #(other, True), #(question, False)]
}

pub fn a_refused_retry_keeps_the_exchange_test() -> Nil {
  use single <- mm.hub
  let hub = mm.with_models(single)
  let person = mm.linked(hub)
  let question = support.fresh("question")
  let _ = say(hub, person, mm.post(person, "model: studio\n" <> question))
  answer(hub.context, question)

  // The hub no longer offers the model of the conversation.
  let refused = say(single, person, mm.post(person, "retry"))
  assert string.contains(refused, "Not accepted")
  assert texts(single, person) == [#(question, False)]
}

pub fn an_answer_that_was_taken_back_does_not_come_to_the_chat_test() -> Nil {
  use hub <- mm.hub
  let person = mm.linked(hub)
  let question = support.fresh("question")
  let _ = say(hub, person, mm.post(person, question))
  mm.finish(hub, mm.claim(hub, question))
  // The answer waits for the next pass, and that pass reads the command first.
  assert !string.contains(
    say(hub, person, mm.post(person, "undo")),
    "the answer",
  )
  mm.pass(hub, person, [])
  assert mm.said(hub, person) == []

  // The answer of a message asked again comes once.
  let _ = say(hub, person, mm.post(person, question))
  mm.finish(hub, mm.claim(hub, question))
  assert say(hub, person, mm.post(person, "retry")) == ""
  mm.finish(hub, mm.claim(hub, question))
  mm.pass(hub, person, [])
  assert list.length(mm.said(hub, person)) == 1
}
