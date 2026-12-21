import exchange
import gleam/int
import gleam/io
import gleam/list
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
    "crash_admission" -> crash_admission()
    "recover" -> recover()
    "reviewer_after_restart" -> reviewer_after_restart()
    "ask_tokens" -> ask_tokens()
    "deliver_token" -> deliver_token()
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

fn crash_admission() {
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
  case
    exchange.ask(
      a,
      alice,
      b,
      team,
      exchange.AskRequest("sum 9 and 3", "crash-admit", "", ""),
    )
  {
    Ok(_) -> {
      io.println("ADMISSION_RETURNED")
      runtime.stop(rt)
      halt(0)
    }
    Error(_) -> {
      io.println("ADMISSION_ERROR")
      runtime.stop(rt)
      halt(1)
    }
  }
}

fn recover() {
  io.println("WORKER_PID " <> pid())
  let key = case env("HANDOFF_KEY") {
    "" -> "lost-ack"
    k -> k
  }
  let rt = runtime.start()
  let assert Ok(alice) =
    runtime.bind(rt, runtime.BindRequest("alice", "analyst", "personal", 600))
  let assert Ok(a) =
    runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  case exchange.receive_delivery(a, alice, key) {
    Ok(runtime.Answer(answer)) -> {
      io.println("RECOVERED 1")
      io.println("A received: " <> answer)
    }
    Error(_) -> io.println("RECOVERED 0")
  }
  runtime.stop(rt)
  halt(0)
}

fn failure_label(f: runtime.Failure) -> String {
  case f {
    runtime.Denied -> "denied"
    runtime.Busy -> "busy"
    runtime.Blocked -> "blocked"
    runtime.Stale -> "stale"
    runtime.Conflict -> "conflict"
    runtime.Unavailable -> "unavailable"
    runtime.Cancelled -> "cancelled"
  }
}

fn reviewer_after_restart() {
  io.println("WORKER_PID " <> pid())
  let rt = runtime.start()
  let session = runtime.session_from_token(env("HANDOFF_TOKEN"))
  let card_id = env("HANDOFF_CARD")
  let review_id = env("HANDOFF_REVIEW")
  let cursor = case int.parse(env("HANDOFF_CURSOR")) {
    Ok(n) -> n
    Error(_) -> 0
  }
  case exchange.review_read(session, review_id) {
    Ok(r) -> io.println("LINK ALLOWED " <> r.review_id)
    Error(f) -> io.println("LINK " <> failure_label(f))
  }
  case exchange.card_view(session, card_id) {
    Ok(view) ->
      io.println("CARD ALLOWED steps=" <> int.to_string(view.step_count))
    Error(f) -> io.println("CARD " <> failure_label(f))
  }
  case exchange.events_view(session, card_id, 0) {
    Ok(page) ->
      io.println("EVENTS ALLOWED n=" <> int.to_string(list.length(page.events)))
    Error(f) -> io.println("EVENTS " <> failure_label(f))
  }
  case exchange.stream_view(session, card_id, cursor) {
    Ok(page) ->
      io.println("SSE ALLOWED n=" <> int.to_string(list.length(page.frames)))
    Error(f) -> io.println("SSE " <> failure_label(f))
  }
  case exchange.range_view(session, card_id, 0, 2) {
    Ok(data) -> io.println("RANGE ALLOWED " <> data)
    Error(f) -> io.println("RANGE " <> failure_label(f))
  }
  case exchange.list_view(session) {
    Ok(items) ->
      io.println("LIST ALLOWED n=" <> int.to_string(list.length(items)))
    Error(f) -> io.println("LIST " <> failure_label(f))
  }
  case exchange.counts_view(session) {
    Ok(c) ->
      io.println(
        "COUNTS cards="
        <> int.to_string(c.cards)
        <> " reviews="
        <> int.to_string(c.reviews)
        <> " steps="
        <> int.to_string(c.steps)
        <> " events="
        <> int.to_string(c.events),
      )
    Error(f) -> io.println("COUNTS " <> failure_label(f))
  }
  runtime.stop(rt)
  halt(0)
}

fn ask_tokens() {
  io.println("WORKER_PID " <> pid())
  let rt = runtime.start()
  let alice = runtime.session_from_token(env("HANDOFF_ALICE_TOKEN"))
  let team = runtime.session_from_token(env("HANDOFF_TEAM_TOKEN"))
  let key = env("HANDOFF_KEY")
  let question = env("HANDOFF_QUESTION")
  case runtime.start_agent(rt, alice, "analyst", "personal", "", []) {
    Error(_) -> {
      io.println("START denied")
      runtime.stop(rt)
      halt(0)
    }
    Ok(a) -> {
      case
        runtime.start_agent(rt, team, "review-agent", "team", "beta", ["alice"])
      {
        Error(_) -> {
          io.println("START denied")
          runtime.stop(rt)
          halt(0)
        }
        Ok(b) -> {
          case
            exchange.ask(
              a,
              alice,
              b,
              team,
              exchange.AskRequest(question, key, "", ""),
            )
          {
            Ok(runtime.Answer(answer)) -> io.println("ASK Ok(" <> answer <> ")")
            Error(f) -> io.println("ASK Error(" <> failure_label(f) <> ")")
          }
          case exchange.receive_delivery(a, alice, key) {
            Ok(runtime.Answer(answer)) ->
              io.println("DELIVERY Ok(" <> answer <> ")")
            Error(f) -> io.println("DELIVERY Error(" <> failure_label(f) <> ")")
          }
          runtime.stop(rt)
          halt(0)
        }
      }
    }
  }
}

fn deliver_token() {
  io.println("WORKER_PID " <> pid())
  let rt = runtime.start()
  let session = runtime.session_from_token(env("HANDOFF_TOKEN"))
  let key = env("HANDOFF_KEY")
  case runtime.start_agent(rt, session, "analyst", "personal", "", []) {
    Error(_) -> io.println("START denied")
    Ok(a) ->
      case exchange.receive_delivery(a, session, key) {
        Ok(runtime.Answer(answer)) -> io.println("DELIVERED " <> answer)
        Error(f) -> io.println("DELIVERY Error(" <> failure_label(f) <> ")")
      }
  }
  runtime.stop(rt)
  halt(0)
}
