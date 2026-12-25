import gleam/dict
import gleam/erlang/process
import launcher/denials
import launcher/report
import sandbox.{Denial}

fn told(_: String, _: String) -> Result(Nil, report.Failure) {
  Ok(Nil)
}

pub fn a_report_that_the_hub_did_not_take_is_made_again_test() -> Nil {
  let reports = process.new_subject()
  let read = fn(seen) {
    Ok(#(
      [Denial("one", at: 1, text: "DENIED a -> mirror.example.com:443 [x]")],
      seen,
    ))
  }
  let report = fn(sandbox, host) {
    process.send(reports, #(sandbox, host))
    Error(report.NotReached)
  }
  let assert Ok(_) = denials.start(read, fn(_) { Nil }, report, period_ms: 5)
  assert process.receive(reports, 1000) == Ok(#("one", "mirror.example.com"))
  assert process.receive(reports, 1000) == Ok(#("one", "mirror.example.com"))
}

pub fn a_denial_reaches_the_log_once_test() -> Nil {
  let log = process.new_subject()
  let read = fn(seen) {
    case dict.is_empty(seen) {
      True ->
        Ok(#(
          [Denial("one", at: 1_500_000_000, text: "NET:OPEN")],
          dict.from_list([#("one", 1_500_000_000)]),
        ))
      False -> Ok(#([], seen))
    }
  }
  let assert Ok(_) =
    denials.start(read, process.send(log, _), told, period_ms: 5)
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
    denials.start(read, process.send(log, _), told, period_ms: 5)
  assert process.receive(asked, 1000) == Ok(sandbox.nothing_seen())
  assert process.receive(asked, 1000) == Ok(sandbox.nothing_seen())
  assert process.receive(log, 1000)
    == Ok("denials of sandboxes not read: Unavailable(\"lost\")")
}
