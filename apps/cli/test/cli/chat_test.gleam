//// The chat against a stand-in for the hub. The lines of the person are sent
//// when the screen asks for them.

import cli/chat
import cli/chat_screen.{Closed, Terminal, Typed}
import cli/command
import cli/exit
import cli/hub
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http.{Get, Post}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mist.{type Connection, type ResponseData}

/// Where the one turn of the stand-in stands.
type Phase {
  Empty
  Turned(state: String)
}

type Ask {
  Ask(
    method: http.Method,
    path: String,
    body: String,
    to: Subject(#(Int, String)),
  )
}

const done = "\"state\":\"done\",\"answer\":\"{\\\"text\\\":\\\"All sent\\\"}\""

const running = "\"state\":\"running\""

const stopped = "\"state\":\"stopped\""

const card =
  "\"state\":\"waiting\",\"approval\":{\"id\":\"a1\",\"tool\":\"send\",\"arguments\":\"{}\",\"action_digest\":\"d1\",\"expires_at\":\"t\",\"earlier_outcome_unknown\":false}"

const question =
  "\"state\":\"waiting\",\"question\":{\"id\":\"q1\",\"text\":\"Which?\",\"options\":[\"red\",\"blue\"],\"default\":\"red\",\"expires_at\":\"t\"}"

/// A card that a rule gives to Ann.
const others =
  "\"state\":\"waiting\",\"approval\":{\"id\":\"a1\",\"tool\":\"send\",\"arguments\":\"{}\",\"action_digest\":\"d1\",\"expires_at\":\"t\",\"earlier_outcome_unknown\":false,\"waits_for\":[\"Ann\"]}"

/// What the stand-in does beside moving the turn at a request.
type Twist {
  Plain
  /// The decision comes too late: it is refused and the turn has ended.
  TooLate
  /// The question is settled elsewhere after it was read this many times.
  Settled(reads: Int)
}

fn body(state: String) -> String {
  "{\"messages\":[{\"sequence\":1,\"text\":\"go\",\"cancelled\":false,\"correction_read\":null,\"turn\":{\"turn_id\":\"u1\",\"step_count\":3,"
  <> state
  <> "}}]}"
}

const steps =
  "{\"steps\":[{\"number\":1,\"kind\":\"model_call\"},{\"number\":2,\"kind\":\"tool_call\",\"name\":\"send\"},{\"number\":3,\"kind\":\"approval\"}],\"next\":\"3.1.1\",\"more\":false}"

/// A hub that moves its turn to `first` at a send, and ends it at a decision.
fn serve(
  first: String,
  twist: Twist,
  seen: Subject(#(String, String)),
) -> String {
  let ready = process.new_subject()
  process.spawn(fn() {
    let asks = process.new_subject()
    process.send(ready, asks)
    brain(asks, Empty, first, twist, seen)
  })
  let assert Ok(asks) = process.receive(ready, 5000)
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(request) { handle(request, asks) })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  "http://127.0.0.1:" <> int.to_string(at)
}

fn brain(
  asks: Subject(Ask),
  phase: Phase,
  first: String,
  twist: Twist,
  seen: Subject(#(String, String)),
) -> Nil {
  let Ask(method, path, sent, to) = process.receive_forever(asks)
  let #(next, twist) = case method, string.split(path, "/") |> list.reverse {
    Get, ["events", ..] -> {
      process.send(to, #(200, ""))
      #(phase, twist)
    }
    Get, ["steps", ..] -> {
      process.send(to, #(200, steps))
      #(phase, twist)
    }
    Get, _ -> {
      process.send(to, case phase {
        Empty -> #(404, "{\"error\":\"unknown_session\"}")
        Turned(state) -> #(200, body(state))
      })
      case twist {
        Plain | TooLate -> #(phase, twist)
        Settled(reads) ->
          case phase, reads {
            Empty, _ -> #(phase, twist)
            Turned(_), 0 -> #(Turned(done), twist)
            Turned(_), _ -> #(phase, Settled(reads - 1))
          }
      }
    }
    Post, [last, ..] -> {
      process.send(seen, #(last, sent))
      let #(status, answer, next) = case last, twist {
        "messages", Plain | "messages", TooLate | "messages", Settled(..) -> #(
          202,
          "{\"sequence\":1}",
          Turned(first),
        )
        "stop", Plain | "stop", TooLate | "stop", Settled(..) -> #(
          200,
          "{}",
          Turned(stopped),
        )
        _, TooLate -> #(409, "{\"error\":\"approval_expired\"}", Turned(done))
        _, Plain | _, Settled(..) -> #(200, "{}", Turned(done))
      }
      process.send(to, #(status, answer))
      #(next, twist)
    }
    _, _ -> {
      process.send(to, #(404, "{}"))
      #(phase, twist)
    }
  }
  brain(asks, next, first, twist, seen)
}

fn handle(
  request: Request(Connection),
  asks: Subject(Ask),
) -> Response(ResponseData) {
  let assert Ok(read) = mist.read_body(request, 10_000)
  let assert Ok(sent) = bit_array.to_string(read.body)
  let #(status, answer) =
    process.call(asks, 5000, Ask(request.method, request.path, sent, _))
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(answer)))
}

/// Runs a chat. The `lines` are there at the start; `on` answers what the
/// screen shows. Gives all that it showed.
fn talk(
  first: String,
  twist: Twist,
  lines: List(chat_screen.Input),
  on: fn(String, Subject(chat_screen.Input)) -> Nil,
) -> #(String, List(#(String, String))) {
  let seen = process.new_subject()
  let at = hub.Hub(serve(first, twist, seen), hub.Bearer("t"))
  let typed = process.new_subject()
  let shown = process.new_subject()
  list.each(lines, process.send(typed, _))
  let screen =
    Terminal(typed, fn(text) {
      process.send(shown, text)
      on(text, typed)
    })
  assert chat.serve(at, None, Some("c"), None, screen) == Ok(exit.Success)
  #(string.concat(all(shown)), all(seen))
}

fn all(subject: Subject(a)) -> List(a) {
  case process.receive(subject, 0) {
    Ok(one) -> [one, ..all(subject)]
    Error(Nil) -> []
  }
}

fn answering(line: String) -> fn(String, Subject(chat_screen.Input)) -> Nil {
  fn(text, typed) {
    case string.starts_with(text, "Allow this once?") {
      True -> {
        process.send(typed, Typed(line))
        process.send(typed, Closed)
      }
      False -> Nil
    }
  }
}

pub fn a_card_is_shown_with_the_steps_and_a_yes_allows_it_once_test() -> Nil {
  let #(screen, posts) = talk(card, Plain, [Typed("go")], answering("y"))
  let assert [_, _] = string.split(screen, "· send")
  assert string.contains(screen, "Tool: send")
  assert string.contains(screen, "All sent")
  let assert [#("messages", _), #("a1", decision)] = posts
  assert decision == "{\"decision\":\"approve\",\"action_digest\":\"d1\"}"
}

pub fn a_yes_typed_before_the_card_was_seen_does_not_count_test() -> Nil {
  let #(_, posts) = talk(card, Plain, [Typed("go"), Typed("y")], answering("n"))
  let assert [#("messages", _), #("a1", decision), #("messages", later)] = posts
  assert decision == "{\"decision\":\"deny\",\"action_digest\":\"d1\"}"
  assert later == "{\"text\":\"y\"}"
}

pub fn the_end_of_the_input_leaves_a_card_waiting_test() -> Nil {
  let #(screen, posts) =
    talk(card, Plain, [Typed("go"), Closed], fn(_, _) { Nil })
  assert string.contains(screen, "the turn still waits")
  let assert [#("messages", _)] = posts
  Nil
}

pub fn stop_typed_while_a_turn_runs_stops_it_test() -> Nil {
  let #(screen, posts) =
    talk(running, Plain, [Typed("go"), Typed("/stop"), Closed], fn(_, _) { Nil })
  assert string.contains(screen, "Stopped.")
  let assert [#("messages", _), #("stop", _)] = posts
  Nil
}

/// Sends the lines once the screen has shown a text that starts like this.
fn after(
  start: String,
  lines: List(chat_screen.Input),
) -> fn(String, Subject(chat_screen.Input)) -> Nil {
  fn(text, typed) {
    case string.starts_with(text, start) {
      True -> list.each(lines, process.send(typed, _))
      False -> Nil
    }
  }
}

pub fn a_number_answers_a_question_with_its_option_test() -> Nil {
  let #(screen, posts) =
    talk(
      question,
      Plain,
      [Typed("go")],
      after("Your answer", [Typed("2"), Closed]),
    )
  assert string.contains(screen, "2. blue")
  let assert [#("messages", _), #("q1", answer)] = posts
  assert answer == "{\"answer\":\"blue\"}"
  Nil
}

pub fn a_refused_yes_is_shown_and_the_turn_is_still_followed_test() -> Nil {
  let #(screen, _) = talk(card, TooLate, [Typed("go")], answering("y"))
  assert string.contains(screen, "approval_expired")
  assert string.contains(screen, "All sent")
  Nil
}

pub fn a_question_settled_elsewhere_is_withdrawn_test() -> Nil {
  let #(screen, posts) =
    talk(question, Settled(2), [Typed("go")], after("All sent", [Closed]))
  assert string.contains(screen, "No answer is wanted any more.")
  let assert [#("messages", _)] = posts
  Nil
}

pub fn a_card_for_another_person_is_not_asked_and_can_be_left_test() -> Nil {
  let #(screen, posts) =
    talk(
      others,
      Plain,
      [Typed("go")],
      after("The agent waits for the yes of Ann", [Typed("/quit")]),
    )
  assert !string.contains(screen, "Allow this once?")
  let assert [#("messages", _)] = posts
  Nil
}

pub fn the_end_of_the_input_leaves_a_card_for_another_person_test() -> Nil {
  let #(screen, posts) =
    talk(others, Plain, [Typed("go"), Closed], fn(_, _) { Nil })
  assert string.contains(screen, "No more input: the turn still waits.")
  let assert [#("messages", _)] = posts
  Nil
}

pub fn quit_at_a_card_leaves_without_an_answer_test() -> Nil {
  let #(_, posts) =
    talk(
      card,
      Plain,
      [Typed("go")],
      after("Allow this once?", [Typed("/quit")]),
    )
  let assert [#("messages", _)] = posts
  Nil
}

pub fn a_path_or_a_text_of_several_lines_is_a_message_test() -> Nil {
  let send = fn(text) {
    talk(done, Plain, [Typed(text), Closed], fn(_, _) { Nil }).1
  }
  let message = fn(text) {
    [
      #("messages", json.to_string(json.object([#("text", json.string(text))]))),
    ]
  }
  use text <- list.each([
    "/etc/hosts is wrong",
    "/tmp is full",
    "/var/log/syslog",
    "/new plan:\n- one",
    "/stop\n/list",
  ])
  assert send(text) == message(text)
}

pub fn an_unknown_command_is_not_a_message_test() -> Nil {
  let #(screen, posts) =
    talk(done, Plain, [Typed("/lst"), Closed], fn(_, _) { Nil })
  assert string.contains(screen, "No such command.")
  assert posts == []
}

pub fn open_does_not_make_a_conversation_of_a_mistyped_name_test() -> Nil {
  let #(screen, posts) =
    talk(card, Plain, [Typed("/open nope"), Closed], fn(_, _) { Nil })
  assert string.contains(screen, "There is no such conversation.")
  assert posts == []
  Nil
}

pub fn chat_reads_its_arguments_test() -> Nil {
  assert command.parse(["chat"]) == Ok(command.Chat(None, None, None))
  assert command.parse(["chat", "a", "--team", "t", "--model", "m"])
    == Ok(command.Chat(Some("a"), Some("t"), Some("m")))
  assert command.parse(["chat", "a/b"]) == Error(command.WrongName("a/b"))
}
