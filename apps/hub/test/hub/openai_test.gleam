//// The API that clients of OpenAI speak, through a real server.

import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/answer_note
import hub/api_caller
import hub/context.{type Context, Context}
import hub/key_support
import hub/live.{End, Say}
import hub/model_setting
import hub/model_setting_test
import hub/openai_watch as watch
import hub/openai_wire.{Message} as wire
import hub/support.{type Turn, Turn}
import models
import people
import pog
import session_queue
import sessions
import shellout

pub fn ask(
  server: String,
  token: String,
  headers: List(String),
  body: List(#(String, json.Json)),
) -> Subject(String) {
  curl(server <> "/v1/chat/completions", token, [
    "--data",
    json.to_string(json.object(body)),
    "--header",
    "content-type: application/json",
    ..list.flat_map(headers, fn(header) { ["--header", header] })
  ])
}

/// The whole answer with its head, once the hub has ended it.
fn curl(url: String, token: String, more: List(String)) -> Subject(String) {
  let answers = process.new_subject()
  let arguments =
    list.append(
      [
        "--silent",
        "--no-buffer",
        "--include",
        "--max-time",
        "20",
        "--header",
        "authorization: Bearer " <> token,
        ..more
      ],
      [url],
    )
  process.spawn(fn() {
    let assert Ok(output) =
      shellout.command(run: "curl", with: arguments, in: ".", opt: [])
    process.send(answers, output)
  })
  answers
}

pub fn answer(answers: Subject(String)) -> String {
  let assert Ok(output) = process.receive(answers, within: 25_000)
  output
}

pub fn request(
  text: String,
  more: List(#(String, json.Json)),
) -> List(#(String, json.Json)) {
  let message =
    json.object([
      #("role", json.string("user")),
      #("content", json.string(text)),
    ])
  [
    #("model", json.string(support.model)),
    #("messages", json.preprocessed_array([message])),
    ..more
  ]
}

pub fn stream() -> List(#(String, json.Json)) {
  [#("stream", json.bool(True))]
}

/// The turn of the message with this text, once the hub has stored it.
pub fn claimed(context: Context, text: String, left: Int) -> Turn {
  assert left > 0
  let key = support.fresh("claim")
  case support.claim(context, key) {
    #(200, body) ->
      case support.text_of(body, "question") == text {
        True ->
          Turn(
            id: support.text_of(body, "turn_id"),
            token: support.text_of(body, "token"),
            claim_key: key,
          )
        False -> claimed(context, text, left - 1)
      }
    _ -> {
      process.sleep(20)
      claimed(context, text, left - 1)
    }
  }
}

pub fn finish(server: String, turn: Turn, text: String) -> Nil {
  let text = json.object([#("text", json.string(text))]) |> json.to_string
  let assert #(200, _) =
    live.engine(server, turn, "finish", [
      #("answer", json.string(text)),
      #("private_draft", json.string("")),
    ])
  Nil
}

/// The content of every chunk of a stream, in order.
pub fn deltas(output: String) -> List(String) {
  let content = decode.at(["delta", "content"], decode.string)
  let decoder = decode.field("choices", decode.list(content), decode.success)
  string.split(output, "\n")
  |> list.filter_map(fn(line) {
    case line {
      "data: " <> data ->
        case json.parse(data, decoder) {
          Ok([text]) if text != "" -> Ok(text)
          _ -> Error(Nil)
        }
      _ -> Error(Nil)
    }
  })
}

pub fn a_live_spare_answer_is_not_repeated_test() -> Nil {
  use database <- support.with_database
  let primary =
    models.provider(fn(_) {
      Error(models.Interrupted(models.Refused(429, models.NotAsked)))
    })
  let spare =
    models.provider(fn(request) {
      let assert Some(show) = request.show
      let assert Ok(Nil) = show("Blue.")
      Ok(models.Answer(
        "local",
        "{\"content\":\"Blue.\",\"reasoning\":\"\",\"tool_calls\":[]}",
        5,
        7,
        0,
        0,
      ))
    })
  let assert Ok(config) =
    model_setting_test.fast([#("KUMONREN_MODEL_SPARE", "local")])
  let assert [other] = config.additional_models
  let assert Ok(retry) = models.retry_policy(3, 1, 1000, 620_000)
  let context =
    context.Context(
      ..live.personal(database, primary),
      retry:,
      additional_models: [
        model_setting.Model(..other, provider: spare),
      ],
    )
  let server = live.serve(context)
  use options <- list.each([stream(), []])
  let text = support.fresh("colour")
  let answers = ask(server, support.access_token, [], request(text, options))
  let turn = claimed(context, text, 500)
  let model = live.ask_model(server, turn, [#("show_text", json.bool(True))])
  let assert Ok(#(200, _)) = process.receive(model, within: 5000)
  finish(server, turn, "Blue.")
  let output = answer(answers)
  let expected = "Blue.\n\nAnswered by local (spare model)."
  case options {
    [] -> {
      assert string.contains(
        output,
        "\"content\":" <> json.to_string(json.string(expected)),
      )
    }
    _ -> {
      assert string.concat(deltas(output)) == expected
    }
  }
}

pub fn a_stream_passes_the_reply_on_as_it_comes_test() -> Nil {
  let requests = process.new_subject()
  use database <- support.with_database
  let context = live.personal(database, live.provider(requests))
  let server = live.serve(context)
  let conversation = support.fresh("s")
  let text = "Name the colour " <> conversation

  let answers =
    ask(
      server,
      support.access_token,
      ["x-kumonren-conversation: " <> conversation],
      request(text, stream()),
    )
  let turn = claimed(context, text, 500)
  let model = live.ask_model(server, turn, [#("show_text", json.bool(True))])
  let steps = live.stream(requests)
  process.send(steps, Say("It is "))
  // Longer than a look of the hub, so the two parts go out apart.
  process.sleep(1200)
  process.send(steps, Say("blue."))
  process.send(steps, End)
  let assert Ok(#(200, _)) = process.receive(model, within: 5000)
  finish(server, turn, "It is blue.")

  let output = answer(answers)
  assert string.starts_with(output, "HTTP/1.1 200")
  assert string.contains(output, "content-type: text/event-stream")
  assert string.contains(output, "x-kumonren-conversation: " <> conversation)
  assert deltas(output) == ["It is ", "blue."]
  assert string.contains(output, "\"role\":\"assistant\"")
  assert string.contains(output, "\"id\":\"chatcmpl-" <> turn.id <> "\"")
  assert string.contains(output, "\"finish_reason\":\"stop\"")
  assert string.contains(output, "data: [DONE]")
}

pub fn cancelling_a_queued_message_ends_the_request_test() -> Nil {
  use database <- support.with_database
  let context = live.personal(database, live.provider(process.new_subject()))
  let conversation = support.fresh("s")
  let first = support.claimed(context, conversation)
  let stored = process.new_subject()
  let server =
    live.serve(
      Context(..context, accept_with_choice: fn(id, key, text, sandbox, choice) {
        let receipt = context.accept_with_choice(id, key, text, sandbox, choice)
        process.send(stored, receipt)
        receipt
      }),
    )
  let answers =
    ask(
      server,
      support.access_token,
      ["x-kumonren-conversation: " <> conversation],
      request("Wait", []),
    )
  let assert Ok(Ok(sessions.Accepted(sequence))) = process.receive(stored, 5000)
  assert session_queue.cancel(database, conversation, sequence) == Ok(Nil)
  let assert Ok(output) = process.receive(answers, 5000)
  assert string.starts_with(output, "HTTP/1.1 200")
  assert string.contains(
    output,
    "\"content\":\"[Kumonren] The work was stopped.\"",
  )
  assert string.contains(output, "\"finish_reason\":\"stop\"")
  finish(server, first, "Done.")
}

pub fn a_key_gets_the_answer_whole_and_a_repeat_starts_nothing_test() -> Nil {
  let requests = process.new_subject()
  use database <- support.with_database
  let context = live.personal(database, live.provider(requests))
  let server = live.serve(context)
  let key = key_support.key(context, people.local_user.id)
  let again = ["idempotency-key: " <> support.fresh("i")]
  let text = "Count the reports " <> support.fresh("s")

  let answers = ask(server, key.secret, again, request(text, []))
  let turn = claimed(context, text, 500)
  finish(server, turn, "Three.")
  let output = answer(answers)
  assert string.starts_with(output, "HTTP/1.1 200")
  assert string.contains(output, "\"content\":\"Three.\"")
  assert string.contains(output, "\"object\":\"chat.completion\"")
  // The conversation is one of the key.
  let assert Ok(#(_, rest)) =
    string.split_once(output, "x-kumonren-conversation: ")
  let assert Ok(#(name, _)) = string.split_once(rest, "\r\n")
  let #(status, read) = key_support.read(context, key, "sessions/" <> name)
  assert status == 200
  assert string.contains(read, turn.id)

  let repeated = answer(ask(server, key.secret, again, request(text, [])))
  assert string.contains(repeated, "\"content\":\"Three.\"")
  assert string.contains(repeated, "chatcmpl-" <> turn.id)
  let assert #(204, _) = support.claim(context, support.fresh("claim"))
  Nil
}

pub fn a_conversation_that_the_program_names_first_gets_its_history_test() -> Nil {
  let requests = process.new_subject()
  use database <- support.with_database
  let context = live.personal(database, live.provider(requests))
  let server = live.serve(context)
  let named = [
    "x-kumonren-conversation: " <> support.fresh("c"),
    "idempotency-key: " <> support.fresh("i"),
  ]
  let earlier = "What was said before " <> support.fresh("s")
  let history = [
    #("model", json.string(support.model)),
    #(
      "messages",
      json.preprocessed_array(
        list.map(
          [#("user", earlier), #("assistant", "Noted."), #("user", "Go on")],
          fn(said) {
            json.object([
              #("role", json.string(said.0)),
              #("content", json.string(said.1)),
            ])
          },
        ),
      ),
    ),
  ]
  let answers = ask(server, support.access_token, named, history)
  // The agent reads all of it, not the last message alone.
  let whole =
    wire.text(
      [
        Message("user", earlier),
        Message("assistant", "Noted."),
        Message("user", "Go on"),
      ],
      False,
    )
  let turn = claimed(context, whole, 500)
  finish(server, turn, "Gone on.")
  assert string.contains(answer(answers), "\"content\":\"Gone on.\"")
  // A repeat is the same message, so it starts no second turn.
  let repeated = answer(ask(server, support.access_token, named, history))
  assert string.contains(repeated, "chatcmpl-" <> turn.id)
}

pub fn what_is_not_taken_is_refused_in_the_shape_of_the_api_test() -> Nil {
  use database <- support.with_database
  let context = live.personal(database, live.provider(process.new_subject()))
  let server = live.serve(context)
  let refused = fn(token, body, status, code) {
    let output = answer(ask(server, token, [], body))
    assert string.starts_with(output, "HTTP/1.1 " <> status) as output
    assert string.contains(output, "\"code\":\"" <> code <> "\"") as output
    assert string.contains(output, "{\"error\":{\"message\":") as output
  }
  let token = support.access_token
  refused("wrong", request("Hello", []), "401", "unauthorized")
  refused(
    token,
    [#("model", json.string("other")), ..list.drop(request("Hello", []), 1)],
    "404",
    "model_not_found",
  )
  let tools = #("tools", json.preprocessed_array([json.object([])]))
  refused(token, request("Hello", [tools]), "400", "invalid_request")
  refused(token, request("  ", []), "422", "empty_text")
  let models = answer(curl(server <> "/v1/models", token, []))
  assert string.contains(models, "\"id\":\"" <> support.model <> "\"")
}

pub fn the_text_of_a_message_holds_what_the_program_said_test() -> Nil {
  let system = Message("system", "Be short.")
  let first = Message("user", "Hello")
  let reply = Message("assistant", "Hi")
  let last = Message("user", "And now?")
  assert wire.text([last], False) == "And now?"
  assert wire.text([system, first, reply, last], False)
    == "A program sent this conversation. Answer its last message.\n\n## system\nBe short.\n\n## user\nHello\n\n## assistant\nHi\n\n## user\nAnd now?"
  // A conversation that goes on knows what was said before.
  assert wire.text([first, reply, last], True) == "And now?"
  let long = Message("user", string.repeat("a", 32_000))
  let cut = wire.text([long, reply, last], False)
  assert string.contains(cut, "were left out")
  assert !string.contains(cut, "aaaa")
  assert string.contains(cut, "## assistant\nHi")
}

pub fn an_answer_is_shown_without_its_object_test() -> Nil {
  assert wire.readable("{\"text\":\"Done.\"}") == "Done."
  assert wire.readable("{\"deltas\":[]}") == "{\"deltas\":[]}"
  assert wire.readable("plain") == "plain"
  let note = "Answered by local (spare model)."
  let stored = answer_note.store("{\"text\":\"Done.\"}", [note], [])
  assert wire.readable(stored) == "Done.\n\n" <> note
}

pub fn a_request_is_read_test() -> Nil {
  let parts =
    "{\"model\":\"m\",\"messages\":[{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"a\"},{\"type\":\"text\",\"text\":\"b\"}]}],\"tools\":null,\"stream\":true}"
  assert wire.read(parts)
    == Ok(wire.Request("m", [Message("user", "a\nb")], True))
  let picture =
    "{\"model\":\"m\",\"messages\":[{\"role\":\"user\",\"content\":[{\"type\":\"image_url\"}]}]}"
  assert case wire.read(picture) {
    Error(wire.NotAsked(_)) -> True
    Ok(_) -> False
  }
  let answered =
    "{\"model\":\"m\",\"messages\":[{\"role\":\"assistant\",\"content\":\"a\"}]}"
  assert case wire.read(answered) {
    Error(wire.NotAsked(why)) -> string.contains(why, "`user`")
    Ok(_) -> False
  }
  Nil
}

pub fn an_answer_is_given_only_once_its_parts_were_read_test() -> Nil {
  let requests = process.new_subject()
  use database <- support.with_database
  let context = live.personal(database, live.provider(requests))
  let server = live.serve(context)
  let conversation = support.fresh("s")
  let text = "Count the doors " <> conversation

  let answers =
    ask(
      server,
      support.access_token,
      ["x-kumonren-conversation: " <> conversation],
      request(text, []),
    )
  finish(server, claimed(context, text, 500), "Two.")
  let _ = answer(answers)
  let assert Ok([first, ..]) =
    sessions.read_session(context.turns, session_id: conversation)
  let asked = watch.Asked(api_caller.TokenHolder, conversation, first.sequence)
  // The journal cannot be read just now: nothing is told, and nothing ends.
  let pool = process.new_name("no_database")
  let assert Ok(_) = pog.default_config(pool) |> pog.port(1) |> pog.start
  let unread = Context(..context, database: pog.named_connection(pool))
  let assert #(_, [], None) = watch.step(unread, asked, watch.start)
  let assert #(_, ["Two."], Some(watch.Answered)) =
    watch.step(context, asked, watch.start)
  Nil
}
