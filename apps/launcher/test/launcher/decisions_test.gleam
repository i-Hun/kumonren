import gleam/dict
import gleam/erlang/process
import launcher/decisions
import launcher/report
import sandbox.{Decision}

fn told(_: String, _: String) -> Result(Nil, report.Failure) {
  Ok(Nil)
}

fn silent(_: String, _: String) -> Nil {
  Nil
}

pub fn a_report_that_the_hub_did_not_take_is_made_again_test() -> Nil {
  let reports = process.new_subject()
  let read = fn(seen) {
    Ok(#(
      [
        Decision(
          "one",
          at: 1,
          text: "DENIED a -> mirror.example.com:443 [x]",
          refused: True,
        ),
      ],
      seen,
    ))
  }
  let report = fn(sandbox, host) {
    process.send(reports, #(sandbox, host))
    Error(report.NotReached)
  }
  let assert Ok(_) =
    decisions.start(read, fn(_) { Nil }, report, silent, period_ms: 5)
  assert process.receive(reports, 1000) == Ok(#("one", "mirror.example.com"))
  assert process.receive(reports, 1000) == Ok(#("one", "mirror.example.com"))
}

pub fn a_denial_reaches_the_log_once_test() -> Nil {
  let log = process.new_subject()
  let read = fn(seen) {
    case dict.is_empty(seen) {
      True ->
        Ok(#(
          [
            Decision("one", at: 1_500_000_000, text: "NET:OPEN", refused: True),
          ],
          dict.from_list([#("one", 1_500_000_000)]),
        ))
      False -> Ok(#([], seen))
    }
  }
  let assert Ok(_) =
    decisions.start(read, process.send(log, _), told, silent, period_ms: 5)
  assert process.receive(log, 1000)
    == Ok("sandbox one denied at 1970-01-01T00:00:01.5Z: NET:OPEN")
  assert process.receive(log, 100) == Error(Nil)
}

pub fn a_silent_gateway_is_asked_again_for_the_same_test() -> Nil {
  let log = process.new_subject()
  let asked = process.new_subject()
  let read = fn(seen) {
    process.send(asked, seen)
    Error(sandbox.Unavailable("lost"))
  }
  let assert Ok(_) =
    decisions.start(read, process.send(log, _), told, silent, period_ms: 5)
  assert process.receive(asked, 1000) == Ok(sandbox.nothing_seen())
  assert process.receive(asked, 1000) == Ok(sandbox.nothing_seen())
  assert process.receive(log, 1000)
    == Ok("decisions of sandboxes not read: Unavailable(\"lost\")")
}

pub fn a_connection_that_passed_is_told_and_not_logged_test() -> Nil {
  let log = process.new_subject()
  let through = process.new_subject()
  let read = fn(seen) {
    case dict.is_empty(seen) {
      True ->
        Ok(#(
          [
            Decision(
              "one",
              at: 1,
              text: "ALLOWED a -> a.example.com:443 [x]",
              refused: False,
            ),
          ],
          dict.from_list([#("one", 1)]),
        ))
      False -> Ok(#([], seen))
    }
  }
  let passed = fn(sandbox, host) { process.send(through, #(sandbox, host)) }
  let assert Ok(_) =
    decisions.start(read, process.send(log, _), told, passed, period_ms: 5)
  assert process.receive(through, 1000) == Ok(#("one", "a.example.com"))
  assert process.receive(log, 100) == Error(Nil)
}
