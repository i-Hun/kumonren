import gleam/dict
import gleam/erlang/process
import gleam/list
import launcher/decisions
import launcher/report
import launcher/reports
import sandbox.{type Decision, Decision}

/// A gateway that tells these decisions at the first look only.
fn once(
  decisions: List(Decision),
) -> fn(sandbox.Seen) ->
  Result(#(List(Decision), sandbox.Seen), sandbox.Refusal) {
  fn(seen) {
    case dict.is_empty(seen) {
      True -> Ok(#(decisions, dict.from_list([#("one", 1)])))
      False -> Ok(#([], seen))
    }
  }
}

pub fn each_decision_goes_to_its_own_queue_once_test() -> Nil {
  let refused = process.new_subject()
  let passed = process.new_subject()
  let read =
    once([
      Decision(
        "one",
        at: 1,
        text: "NET:OPEN [MED] DENIED a -> mirror.example.com:443 [x]",
        refused: True,
      ),
      Decision(
        "one",
        at: 1,
        text: "NET:OPEN [INFO] ALLOWED a -> a.example.com:443 [x]",
        refused: False,
      ),
    ])
  let assert Ok(_) =
    decisions.start(
      read,
      fn(_) { Nil },
      refused: fn(sandbox, host, _) { process.send(refused, #(sandbox, host)) },
      passed: fn(sandbox, host) { process.send(passed, #(sandbox, host)) },
      period_ms: 5,
    )
  assert process.receive(refused, 1000) == Ok(#("one", "mirror.example.com"))
  assert process.receive(passed, 1000) == Ok(#("one", "a.example.com"))
  assert process.receive(refused, 100) == Error(Nil)
  assert process.receive(passed, 0) == Error(Nil)
}

/// A program that asks without end, and a hub that is away for a moment.
pub fn a_loop_of_refused_connections_is_one_report_test() -> Nil {
  let asked = process.new_subject()
  let log = process.new_subject()
  let queue = reports.new()
  let hub = fn(sandbox, host) {
    let answer = process.new_subject()
    process.send(asked, #(sandbox, host, answer))
    let assert Ok(answer) = process.receive(answer, 1000)
    answer
  }
  let assert Ok(_) =
    reports.start(
      queue,
      reports.Settings(..reports.hourly("denied"), retry_ms: 5),
      hub,
      reports.Write(process.send(log, _), warning: fn(_) { Nil }),
    )
  let read = fn(seen) {
    Ok(#(
      [Decision("one", at: 1, text: "DENIED a -> b.org:443 [x]", refused: True)],
      seen,
    ))
  }
  let assert Ok(_) =
    decisions.start(
      read,
      fn(_) { Nil },
      refused: fn(sandbox, host, line) {
        reports.add(queue, sandbox, host, line)
      },
      passed: fn(_, _) { Nil },
      period_ms: 5,
    )
  let assert Ok(#("one", "b.org", answer)) = process.receive(asked, 1000)
  process.send(answer, Error(report.NotReached))
  let assert Ok(#("one", "b.org", answer)) = process.receive(asked, 1000)
  process.send(answer, Ok(Nil))
  assert process.receive(asked, 200) == Error(Nil)
  // The line says why, and only once too.
  assert process.receive(log, 0)
    == Ok("sandbox one denied: DENIED a -> b.org:443 [x]")
  assert process.receive(log, 0) == Error(Nil)
}

pub fn a_silent_gateway_is_asked_again_for_the_same_test() -> Nil {
  let log = process.new_subject()
  let asked = process.new_subject()
  let read = fn(seen) {
    process.send(asked, seen)
    Error(sandbox.Unavailable("lost"))
  }
  let assert Ok(_) =
    decisions.start(
      read,
      process.send(log, _),
      refused: fn(_, _, _) { Nil },
      passed: fn(_, _) { Nil },
      period_ms: 5,
    )
  assert process.receive(asked, 1000) == Ok(sandbox.nothing_seen())
  assert process.receive(asked, 1000) == Ok(sandbox.nothing_seen())
  assert process.receive(log, 1000)
    == Ok("decisions of sandboxes not read: Unavailable(\"lost\")")
}

/// The lines of OpenShell 0.1.11, with the program and without.
pub fn the_host_is_read_from_both_kinds_of_lines_test() -> Nil {
  use #(line, host) <- list.each([
    #("NET:OPEN [MED] DENIED /usr/bin/curl(64) -> a.org:443 [x]", "a.org"),
    #("NET:OPEN [MED] DENIED /usr/bin/ssh(64) -> a.org:22 [x]", "a.org:22"),
    #("NET:FAIL [MED] DENIED a.org:80 [reason:no https://b.org/]", "a.org:80"),
    #("HTTP:GET [MED] DENIED curl(88) -> GET http://a.org/x [x]", "a.org:80"),
    #(
      "HTTP:GET [MED] DENIED curl(88) -> GET http://a.org:8080/ [x]",
      "a.org:8080",
    ),
    #("HTTP:PUT [INFO] ALLOWED curl(88) -> PUT https://a.org/x|y [x]", "a.org"),
    #("HTTP:GET [MED] DENIED GET http://me:secret@a.org/x?k=1 [x]", "a.org:80"),
    #("NET:OPEN [MED] DENIED", "unknown"),
    #("HTTP:GET [MED] DENIED", "unknown"),
  ])
  assert #(line, decisions.host(line)) == #(line, host)
}
