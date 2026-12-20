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
  let assert Ok(alice) =
    runtime.bind(rt, runtime.BindRequest("alice", "analyst", "personal", 600))
  let assert Ok(team) =
    runtime.bind(
      rt,
      runtime.BindRequest("team-beta", "review-agent", "team", 600),
    )
  let assert Ok(a) =
    runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  let assert Ok(b) =
    runtime.start_agent(rt, team, "review-agent", "team", "beta", ["alice"])
  let assert Ok(runtime.Answer(_)) =
    exchange.ask(
      a,
      alice,
      b,
      team,
      exchange.AskRequest("sum 9 and 3", "lost-ack", "", ""),
    )
  runtime.stop(rt)
  halt(0)
}

fn recover() {
  io.println("WORKER_PID " <> pid())
  let rt = runtime.start()
  let assert Ok(alice) =
    runtime.bind(rt, runtime.BindRequest("alice", "analyst", "personal", 600))
  let assert Ok(a) =
    runtime.start_agent(rt, alice, "analyst", "personal", "", [])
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
