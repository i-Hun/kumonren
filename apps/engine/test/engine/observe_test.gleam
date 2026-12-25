import engine/observe
import engine/turn
import gleam/otp/static_supervisor as supervisor
import gleam/string
import metrics

pub fn ready_while_the_hub_answers_and_nothing_drains_test() -> Nil {
  let tally = metrics.tally()
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(metrics.supervised(tally))
    |> supervisor.start
  let ready = fn(draining) { observe.ready(metrics.read(tally), draining) }
  assert !ready(False)
  observe.note(tally, observe.HubAnswered)
  assert ready(False)
  assert !ready(True)
  observe.note(tally, observe.ClaimFailed)
  assert !ready(False)
  observe.note(tally, observe.Began)
  observe.note(tally, observe.Began)
  observe.note(tally, observe.Ended(turn.Failed("code")))
  let text = metrics.render(observe.families(metrics.read(tally)))
  assert string.contains(text, "kumonren_engine_turns_running 1\n")
  assert string.contains(text, "{outcome=\"failed\"} 1\n")
  assert string.contains(text, "kumonren_engine_claim_errors_total 1\n")
  assert string.contains(text, "kumonren_engine_hub_up 0\n")
}
