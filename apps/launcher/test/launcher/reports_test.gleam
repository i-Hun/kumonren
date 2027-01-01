import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/result
import launcher/report
import launcher/reports

/// A report that waits for the answer of the test.
type Asked {
  Asked(
    sandbox: String,
    host: String,
    reply: Subject(Result(Nil, report.Failure)),
  )
}

fn queue(
  window_ms: Int,
  capacity: Int,
  remembered: Int,
) -> #(reports.Queue, Subject(Asked), Subject(String)) {
  let asked = process.new_subject()
  let log = process.new_subject()
  let queue = reports.new()
  let told = fn(sandbox, host) {
    let reply = process.new_subject()
    process.send(asked, Asked(sandbox, host, reply))
    process.receive(reply, 1000) |> result.unwrap(Error(report.NotReached))
  }
  let settings =
    reports.Settings(
      decision: "denied",
      window_ms:,
      retry_ms: 5,
      capacity:,
      per_sandbox: 32,
      remembered:,
    )
  let write =
    reports.Write(connection: process.send(log, _), warning: fn(line) {
      process.send(log, "warning: " <> line)
    })
  let assert Ok(_) = reports.start(queue, settings, told, write)
  #(queue, asked, log)
}

fn take(
  asked: Subject(Asked),
  answer: Result(Nil, report.Failure),
) -> #(String, String) {
  let assert Ok(Asked(sandbox:, host:, reply:)) = process.receive(asked, 1000)
  process.send(reply, answer)
  #(sandbox, host)
}

pub fn a_refusal_is_reported_until_the_hub_takes_it_test() -> Nil {
  let #(queue, asked, log) = queue(60_000, 8, 64)
  reports.add(queue, "a-1", "evil.example.com", "evil.example.com")
  assert process.receive(log, 1000)
    == Ok("sandbox a-1 denied: evil.example.com")
  assert take(asked, Error(report.NotReached)) == #("a-1", "evil.example.com")
  assert take(asked, Error(report.NotReached)) == #("a-1", "evil.example.com")
  assert take(asked, Ok(Nil)) == #("a-1", "evil.example.com")
  assert process.receive(asked, 100) == Error(Nil)
}

pub fn repeats_within_the_window_are_one_report_test() -> Nil {
  let #(queue, asked, log) = queue(60_000, 8, 64)
  list.repeat(Nil, 100)
  |> list.each(fn(_) {
    reports.add(queue, "a-1", "evil.example.com", "evil.example.com")
  })
  reports.add(queue, "b-2", "evil.example.com", "evil.example.com")
  assert take(asked, Ok(Nil)) == #("a-1", "evil.example.com")
  assert take(asked, Ok(Nil)) == #("b-2", "evil.example.com")
  assert process.receive(asked, 100) == Error(Nil)
  let assert Ok(_) = process.receive(log, 1000)
  let assert Ok(_) = process.receive(log, 1000)
  assert process.receive(log, 0) == Error(Nil)
}

pub fn after_the_window_a_repeat_is_told_again_test() -> Nil {
  let #(queue, asked, _) = queue(50, 8, 64)
  reports.add(queue, "a-1", "evil.example.com", "evil.example.com")
  assert take(asked, Ok(Nil)) == #("a-1", "evil.example.com")
  process.sleep(100)
  reports.add(queue, "a-1", "evil.example.com", "evil.example.com")
  assert take(asked, Ok(Nil)) == #("a-1", "evil.example.com")
}

pub fn a_full_queue_is_logged_and_takes_no_more_test() -> Nil {
  let #(queue, asked, log) = queue(60_000, 2, 64)
  let add = fn(host) { reports.add(queue, "a-1", host, host) }
  list.each(["a.org", "b.org", "c.org", "d.org"], add)
  assert process.receive(log, 1000) == Ok("sandbox a-1 denied: a.org")
  assert process.receive(log, 1000) == Ok("sandbox a-1 denied: b.org")
  assert process.receive(log, 1000)
    == Ok(
      "warning: some denied connections of sandbox a-1 are not told: "
      <> "too many wait for the hub",
    )
  // Said once.
  assert process.receive(log, 100) == Error(Nil)
  assert take(asked, Ok(Nil)) == #("a-1", "a.org")
  assert take(asked, Ok(Nil)) == #("a-1", "b.org")
  assert process.receive(asked, 100) == Error(Nil)
  // What the hub has taken holds no place.
  add("c.org")
  assert take(asked, Ok(Nil)) == #("a-1", "c.org")
  add("a.org")
  assert process.receive(asked, 100) == Error(Nil)
}

pub fn the_oldest_told_ones_are_forgotten_test() -> Nil {
  let #(queue, asked, _) = queue(60_000, 8, 4)
  let add = fn(sandbox) { reports.add(queue, sandbox, "a.org", "a.org") }
  let told = fn(sandbox) {
    add(sandbox)
    assert take(asked, Ok(Nil)) == #(sandbox, "a.org")
  }
  list.each(["a-1", "b-2", "c-3", "d-4"], told)
  add("a-1")
  assert process.receive(asked, 100) == Error(Nil)
  // One more than it remembers, and one that waits after that.
  list.each(["e-5", "f-6"], told)
  add("f-6")
  assert process.receive(asked, 100) == Error(Nil)
  told("a-1")
}

pub fn one_sandbox_cannot_crowd_out_the_others_test() -> Nil {
  let #(queue, asked, log) = queue(60_000, 40, 64)
  let hosts =
    list.repeat(Nil, 45)
    |> list.index_map(fn(_, n) { int.to_string(n) <> ".org" })
  list.each(hosts, fn(host) { reports.add(queue, "a-1", host, host) })
  reports.add(queue, "b-2", "a.org", "a.org")
  assert logged(
    log,
    "warning: some denied connections of sandbox a-1 are not told: "
      <> "it has too many",
  )
  assert logged(log, "sandbox b-2 denied: a.org")
  // Those that were told count too, until the window is over.
  list.take(hosts, 32)
  |> list.each(fn(host) {
    assert take(asked, Ok(Nil)) == #("a-1", host)
  })
  assert take(asked, Ok(Nil)) == #("b-2", "a.org")
  reports.add(queue, "a-1", "late.org", "late.org")
  assert process.receive(asked, 100) == Error(Nil)
}

fn logged(log: Subject(String), line: String) -> Bool {
  case process.receive(log, 1000) {
    Ok(found) -> found == line || logged(log, line)
    Error(Nil) -> False
  }
}
