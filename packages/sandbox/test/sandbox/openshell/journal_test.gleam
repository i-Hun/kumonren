import protobuf as wire
import sandbox/domain.{Decision}
import sandbox/openshell/journal

const refused =
  "NET:OPEN [MED] DENIED /usr/bin/curl(64) -> a.org:443 [policy:- engine:opa]"

/// `SandboxLogLine`.
fn line(level: String, text: String) -> BitArray {
  wire.message([
    wire.bytes(102, journal.time(5_000_000_007)),
    wire.text(3, level),
    wire.text(5, text),
  ])
}

fn decisions(
  lines: List(BitArray),
) -> Result(List(domain.Decision), wire.Malformed) {
  let answer = case lines {
    [] -> []
    [first] -> [wire.bytes(1, first)]
    [first, second, ..] -> [wire.bytes(1, first), wire.bytes(1, second)]
  }
  let assert Ok(fields) = wire.read(wire.message(answer))
  journal.decisions(fields)
}

pub fn time_is_seconds_and_nanoseconds_test() -> Nil {
  assert journal.time(5_000_000_007) == <<0x08, 5, 0x10, 7>>
}

pub fn connections_let_through_and_refused_are_told_test() -> Nil {
  let expected = Decision(at: 5_000_000_007, text: refused, refused: True)
  assert decisions([]) == Ok([])
  assert decisions([line("OCSF", refused), line("OCSF", refused)])
    == Ok([expected, expected])
  let allowed = "NET:OPEN [INFO] ALLOWED /usr/bin/curl(64) -> a.org:443"
  assert decisions([line("OCSF", allowed)])
    == Ok([Decision(5_000_000_007, allowed, False)])
  let none = fn(level, text) { decisions([line(level, text)]) == Ok([]) }
  assert none("OCSF", "NET:CLOSE [INFO] /usr/bin/curl(64) -> a.org:443")
  assert none("OCSF", "PROC:LAUNCH [INFO] echo NET:OPEN [MED] DENIED")
  // An ordinary line may repeat what a program of the agent wrote.
  assert none("INFO", refused)
}

pub fn a_request_can_be_refused_too_test() -> Nil {
  let text = "HTTP:GET [MED] DENIED GET http://a.org/ [policy:- engine:opa]"
  assert decisions([line("OCSF", text)])
    == Ok([Decision(5_000_000_007, text, True)])
}

pub fn a_denial_stays_one_line_test() -> Nil {
  let text = "NET:OPEN [MED] DENIED a\nsandbox b denied"
  let one_line = "NET:OPEN [MED] DENIED a sandbox b denied"
  assert decisions([line("OCSF", text)])
    == Ok([Decision(5_000_000_007, one_line, True)])
}

pub fn unreadable_answer_is_an_error_test() -> Nil {
  assert decisions([<<0x12, 0x07, 0x74>>])
    == Error(wire.FieldCut(field: 2, bytes: 7))
}
