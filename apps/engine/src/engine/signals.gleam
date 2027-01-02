//// One outstanding wait for the whole engine. A cursor is meaningful only to
//// the hub; send it back even if a reply was lost in between.

import engine/http_reply.{type Reply}
import engine/idle_workers
import engine/protocol
import ffi
import gleam/bit_array
import gleam/dynamic/decode
import gleam/erlang/process.{type Name}
import gleam/json
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result

pub type Wait =
  fn(String) -> Reply

pub fn http(hub_url: String, token: String) -> Wait {
  let url = hub_url <> "/internal/v1/turns/signals"
  let headers = [
    #("authorization", "Bearer " <> token),
    #("connection", "close"),
    protocol.header,
  ]
  fn(body) {
    ffi.http_wait(
      url:,
      headers:,
      content_type: "application/json",
      body: bit_array.from_string(body),
      timeout_ms: 25_000,
    )
    |> http_reply.read
  }
}

type Cursors {
  Cursors(work: String, stop: String)
}

fn cursors() -> decode.Decoder(Cursors) {
  use work <- decode.field("work", decode.string)
  use stop <- decode.field("stop", decode.string)
  decode.success(Cursors(work:, stop:))
}

/// Not significant: the last drained worker ends the tree even during a wait.
pub fn supervised(
  wait: Wait,
  line: Name(idle_workers.Message),
  renewers: List(Name(Nil)),
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() {
    let pid =
      process.spawn(fn() { listen(wait, line, renewers, Cursors("", "")) })
    Ok(actor.Started(pid:, data: Nil))
  })
}

type Failure {
  NoRoute
  Unavailable
}

fn poll(wait: Wait, last: Cursors) -> Result(Cursors, Failure) {
  let body =
    json.object([
      #("work", json.string(last.work)),
      #("stop", json.string(last.stop)),
    ])
    |> json.to_string
  case wait(body) {
    Ok(#(200, reply)) ->
      json.parse(reply, cursors()) |> result.replace_error(Unavailable)
    Ok(#(404, _)) -> Error(NoRoute)
    Ok(_) | Error(_) -> Error(Unavailable)
  }
}

fn listen(
  wait: Wait,
  line: Name(idle_workers.Message),
  renewers: List(Name(Nil)),
  last: Cursors,
) -> Nil {
  let began = ffi.monotonic_ms()
  case poll(wait, last) {
    Ok(current) -> {
      case last.work != current.work {
        True -> idle_workers.wake(line)
        False -> Nil
      }
      case last.stop != current.stop {
        True -> list.each(renewers, check)
        False -> Nil
      }
      // Even an endpoint that immediately returns the same cursors must
      // not spin. A normal, timed-out wait can rearm without any pause.
      case current == last && ffi.monotonic_ms() - began < 1000 {
        True -> process.sleep(1000)
        False -> Nil
      }
      listen(wait, line, renewers, current)
    }
    Error(failure) -> {
      case failure {
        NoRoute -> process.sleep(5000)
        Unavailable -> process.sleep(1000)
      }
      listen(wait, line, renewers, last)
    }
  }
}

// A name exists only while its slot renews a lease. Sending by timer drops
// the hint if that process has gone away, even as the message is sent.
fn check(renewer: Name(Nil)) -> Nil {
  let _ = process.send_after(process.named_subject(renewer), 0, Nil)
  Nil
}
