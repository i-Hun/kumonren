//// A hub in memory for the engine tests: it keeps the journal, answers a
//// repeated key as the first time, and leaves the model to the test.

import agent_loop
import engine/http_reply
import engine/hub_client.{type Call}
import engine/launcher
import engine/turn
import ffi
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None}
import gleam/string

pub type Reply =
  http_reply.Reply

/// For a request whose outcome the engine does not hear.
pub const no_reply: Reply = Error(http_reply.Unanswered(ffi.HttpTimeout))

pub type Hub {
  Hub(send: hub_client.Send, calls: fn() -> List(Call), pid: process.Pid)
}

/// Run with the default steering policy and no delay between model retries.
pub fn run(send: hub_client.Send, claimed: hub_client.Turn) -> turn.End {
  run_until(send, claimed, agent_loop.skip_batches, fn() { False })
}

/// As `run`, with its own steering policy and drain.
pub fn run_until(
  send: hub_client.Send,
  claimed: hub_client.Turn,
  policy: agent_loop.SteerPolicy,
  draining: fn() -> Bool,
) -> turn.End {
  turn.run_with(
    send,
    broken_launcher,
    claimed,
    model_pause_ms: 0,
    stop_limit_ms: 30_000,
    steer_policy: policy,
    draining: draining,
  )
}

/// Every request to it breaks off. Unlike a launcher that nothing answers for,
/// it is not looked for again.
fn broken_launcher(sandbox: hub_client.Sandbox) -> launcher.Launcher {
  launcher.over(fn(_) { Error(http_reply.Unanswered(ffi.HttpBroken)) }, sandbox)
}

type State {
  State(
    calls: List(Call),
    /// The lists of events as they came, newest first, without the brackets.
    events: List(String),
    answers: Dict(String, Reply),
  )
}

type Message {
  Asked(Call, Subject(Reply))
  Read(Subject(List(Call)))
}

/// `serve` gets every request that is not about the journal, the first time
/// its key comes. Every action has keys of its own.
pub fn start(serve: fn(String, Call) -> Reply) -> Hub {
  let ready = process.new_subject()
  let pid =
    process.spawn_unlinked(fn() {
      let inbox = process.new_subject()
      process.send(ready, inbox)
      loop(inbox, serve, State([], [], dict.new()))
    })
  let assert Ok(inbox) = process.receive(ready, within: 1000)
  Hub(
    send: fn(call) { process.call(inbox, 60_000, Asked(call, _)) },
    calls: fn() { process.call(inbox, 5000, Read) },
    pid:,
  )
}

fn loop(
  inbox: Subject(Message),
  serve: fn(String, Call) -> Reply,
  state: State,
) -> Nil {
  case process.receive_forever(inbox) {
    Read(reply) -> {
      process.send(reply, list.reverse(state.calls))
      loop(inbox, serve, state)
    }
    Asked(call, reply) -> {
      let #(answer, state) = answer(serve, state, call)
      process.send(reply, answer)
      loop(inbox, serve, State(..state, calls: [call, ..state.calls]))
    }
  }
}

pub fn action(call: Call) -> String {
  let assert Ok(action) = string.split(call.path, "/") |> list.last
  action
}

fn answer(
  serve: fn(String, Call) -> Reply,
  state: State,
  call: Call,
) -> #(Reply, State) {
  let action = action(call)
  let id = action <> "/" <> call.key
  let events = list.reverse(state.events)
  case action, dict.get(state.answers, id) {
    "steering", _ -> #(Ok(#(200, "{\"messages\":[]}")), state)
    "history", _ -> #(
      Ok(#(200, "{\"entries\":[" <> string.join(events, ",") <> "]}")),
      state,
    )
    "context", _ -> {
      let said =
        list.filter(events, fn(list) {
          !string.starts_with(list, "{\"kind\":\"started\"")
          && !string.starts_with(list, "{\"kind\":\"held\"")
          && !string.starts_with(list, "{\"kind\":\"summary\"")
        })
      let messages = string.join(said, ",")
      #(
        Ok(#(200, "{\"state\":\"ready\",\"messages\":[" <> messages <> "]}")),
        state,
      )
    }
    "events", Ok(answer) -> #(answer, state)
    "events", Error(Nil) -> {
      let answer = Ok(#(200, "{\"state\":\"recorded\"}"))
      let body = string.drop_start(call.body, string.length("{\"events\":["))
      let events = case string.split_once(body, "],\"replay\":") {
        Ok(#(events, _)) -> events
        Error(Nil) -> string.drop_end(body, 2)
      }
      #(
        answer,
        State(
          ..state,
          events: [events, ..state.events],
          answers: dict.insert(state.answers, id, answer),
        ),
      )
    }
    // A saved model answer comes again without another request.
    "model-calls", Ok(answer) -> #(answer, state)
    "model-calls", Error(Nil) -> {
      let answer = serve(action, call)
      let answers = case answer {
        Ok(#(200, _)) -> dict.insert(state.answers, id, answer)
        _ -> state.answers
      }
      #(answer, State(..state, answers:))
    }
    _, _ -> #(serve(action, call), state)
  }
}

/// Gives 1, 2 and so on, to whichever process asks.
pub fn counter() -> fn() -> Int {
  let ready = process.new_subject()
  process.spawn_unlinked(fn() {
    let inbox = process.new_subject()
    process.send(ready, inbox)
    count(inbox, 1)
  })
  let assert Ok(inbox) = process.receive(ready, within: 1000)
  fn() { process.call(inbox, 1000, fn(reply) { reply }) }
}

fn count(inbox: Subject(Subject(Int)), number: Int) -> Nil {
  let reply = process.receive_forever(inbox)
  process.send(reply, number)
  count(inbox, number + 1)
}
