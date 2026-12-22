//// Rules of a turn, without a database.

import gleam/option.{type Option, None, Some}
import gleam/string
import sessions/domain
import sessions/read_session/rows

fn content(
  state: String,
  failure_code: Option(String),
  answer: Option(String),
  draft: Option(String),
) -> domain.TurnContent {
  let assert Ok(content) =
    domain.content(
      "t-1",
      "s-1",
      "why?",
      state,
      None,
      failure_code,
      answer,
      draft,
    )
  content
}

fn running() -> domain.TurnContent {
  content("running", None, None, None)
}

fn done(answer: String, draft: String) -> domain.TurnContent {
  let assert Ok(content) =
    domain.content(
      "t-1",
      "s-1",
      "why?",
      "done",
      Some("worker-1"),
      None,
      Some(answer),
      Some(draft),
    )
  content
}

fn failed(code: String) -> domain.TurnContent {
  content("failed", Some(code), None, None)
}

fn complete(answer: String, draft: String) -> domain.Complete {
  let assert Ok(request) = domain.complete("t-1", answer, draft)
  request
}

fn fail(code: String) -> domain.Fail {
  let assert Ok(request) = domain.fail("t-1", code)
  request
}

pub fn open_decisions_test() {
  assert domain.decide_open(Some("first"), None) == domain.OpenReplay("first")
  assert domain.decide_open(None, Some(#("s-2", 1)))
    == domain.OpenRefuse(domain.TurnIdReused)
  assert domain.decide_open(None, None) == domain.OpenWrite
}

pub fn claim_decisions_test() {
  assert domain.decide_claim(None, Some(running())) == domain.ClaimWrite
  assert domain.decide_claim(None, None) == domain.ClaimNothing
  assert domain.decide_claim(Some(running()), None)
    == domain.ClaimReplay("t-1", "s-1", "why?")
  assert domain.decide_claim(Some(done("a", "d")), None)
    == domain.ClaimRefuse(domain.ClaimFinished)
  assert domain.decide_claim(Some(failed("c")), None)
    == domain.ClaimRefuse(domain.ClaimFinished)
}

pub fn complete_decisions_test() {
  let request = complete("answer", "draft")
  assert domain.decide_complete(request, Some(running()))
    == domain.CompleteRefuse(domain.NotClaimed)
  assert domain.decide_complete(request, Some(claimed_running()))
    == domain.CompleteWrite
  assert domain.decide_complete(request, Some(done("answer", "draft")))
    == domain.CompleteReplay
  assert domain.decide_complete(request, Some(done("other", "draft")))
    == domain.CompleteRefuse(domain.TurnFinished)
  assert domain.decide_complete(request, Some(done("answer", "other")))
    == domain.CompleteRefuse(domain.TurnFinished)
  assert domain.decide_complete(request, Some(failed("c")))
    == domain.CompleteRefuse(domain.TurnFinished)
  assert domain.decide_complete(request, None)
    == domain.CompleteRefuse(domain.UnknownTurn)
}

fn claimed_running() -> domain.TurnContent {
  let assert Ok(content) =
    domain.content(
      "t-1",
      "s-1",
      "why?",
      "running",
      Some("worker-1"),
      None,
      None,
      None,
    )
  content
}

pub fn fail_decisions_test() {
  assert domain.decide_fail(fail("engine_crashed"), Some(running()))
    == domain.FailWrite
  assert domain.decide_fail(fail("engine_crashed"), Some(claimed_running()))
    == domain.FailWrite
  assert domain.decide_fail(
      fail("engine_crashed"),
      Some(failed("engine_crashed")),
    )
    == domain.FailReplay
  assert domain.decide_fail(fail("other"), Some(failed("engine_crashed")))
    == domain.FailRefuse(domain.TurnFinished)
  assert domain.decide_fail(fail("engine_crashed"), Some(done("a", "d")))
    == domain.FailRefuse(domain.TurnFinished)
  assert domain.decide_fail(fail("engine_crashed"), None)
    == domain.FailRefuse(domain.UnknownTurn)
}

pub fn impossible_rows_are_defects_test() {
  let assert Error(_) = domain.state("running", None, Some("a"), None)
  let assert Error(_) = domain.state("done", None, Some("a"), None)
  let assert Error(_) = domain.state("done", Some("c"), Some("a"), Some("d"))
  let assert Error(_) = domain.state("failed", None, None, None)
  let assert Error(_) = domain.state("failed", Some("c"), Some("a"), None)
  let assert Error(_) = domain.state("lost", None, None, None)
  let row = rows.TurnRow("t-1", "done", None, None, None, None)
  let assert Error(_) = rows.entry(1, "text", Some(row))
  let assert Ok(entry) = rows.entry(1, "text", None)
  assert entry.turn == None
}

pub fn limits_pass_test() {
  let long_answer = string.repeat("a", domain.answer_limit)
  let assert Ok(_) = domain.complete("t-1", long_answer, "")
  let code = string.repeat("a", 64)
  let assert Ok(_) = domain.fail("t-1", code)
  let assert Ok(_) = domain.open("t-1", "s-1", 1)
  let assert Ok(_) = domain.claim("worker-1")
  let assert Ok(_) = domain.read("s-1")
}
