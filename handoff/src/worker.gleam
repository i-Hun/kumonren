import exchange
import gleam/io
import runtime

@external(erlang, "process_ffi", "env")
fn env(name: String) -> String

@external(erlang, "process_ffi", "pid")
fn pid() -> String

@external(erlang, "process_ffi", "halt")
fn halt(code: Int) -> Nil

pub fn main() {
  case env("HANDOFF_WORKER_MODE") {
    "crash" -> crash()
    "recover" -> recover()
    _ -> {
      io.println("UNKNOWN WORKER MODE")
      halt(2)
    }
  }
}

fn crash() {
  io.println("WORKER_PID " <> pid())
  let rt = runtime.start()
  let alice = runtime.bind(rt, "alice")
  let team = runtime.bind(rt, "team-beta")
  let a = runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  let b =
    runtime.start_agent(rt, team, "review-agent", "team", "beta", [
      "alice",
    ])
  let assert Ok(runtime.Answer(_)) =
    exchange.ask(a, b, "sum 9 and 3", "lost-ack")
  runtime.stop(rt)
  halt(0)
}

fn recover() {
  io.println("WORKER_PID " <> pid())
  let rt = runtime.start()
  let alice = runtime.bind(rt, "alice")
  let a = runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  case exchange.receive_delivery(a, alice, "lost-ack") {
    Ok(runtime.Answer(answer)) -> {
      io.println("RECOVERED 1")
      io.println("A received: " <> answer)
    }
    Error(_) -> io.println("RECOVERED 0")
  }
  runtime.stop(rt)
  halt(0)
}
