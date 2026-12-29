import gleam/erlang/process
import gleam/option.{None, Some}
import gleam/string
import hub/context.{Context}
import hub/delegation_support as split
import hub/stalls
import hub/support
import hub/team_board_support as board
import turn_progress as progress
import usage_requests

pub fn a_silent_executor_keeps_its_claim_without_advancing_the_payer_test() -> Nil {
  use world <- board.with_world
  let db = world.database
  let entered = process.new_subject()
  let done = process.new_subject()
  let provider =
    support.provider(process.new_subject(), support.model, fn() {
      let release = process.new_subject()
      process.send(entered, release)
      let assert Ok(Nil) = process.receive(release, within: 10_000)
      Nil
    })
  let hub = Context(..world.context, provider: Some(provider))
  let lead = split.lead(world).turn
  let part = split.part(support.fresh("Silent"), "")
  let arguments =
    string.replace(
      split.arguments([part], 60),
      "\"parts\":",
      "\"background\":true,\"parts\":",
    )
  let assert #(200, _) = split.call(hub, lead, arguments)
  let #(worker, _) = split.take(hub, part.title)
  let inspect = fn(id, warn, grace) {
    let policy = progress.Policy(warn, grace, 1, 60)
    assert progress.check(db, id, 1, policy, stalls.review) == Ok(Nil)
    progress.warning(db, id)
  }
  // Neither the send nor the settlement should clear the lead's warning.
  let assert Ok(Some(warning)) = inspect(lead.id, 0, 60)
  process.spawn(fn() {
    support.call(
      hub,
      worker,
      worker.token,
      "model-calls",
      "model-1",
      support.model_body(support.model),
    )
    |> process.send(done, _)
  })
  let assert Ok(release) = process.receive(entered, within: 5000)
  process.sleep(1100)
  let first = inspect(worker.id, 1, 1)
  let payer = inspect(lead.id, 60, 60)
  process.sleep(1100)
  let second = inspect(worker.id, 1, 1)
  let renewed = support.call(hub, worker, worker.token, "renew", "r", [])
  process.send(release, Nil)
  let assert Ok(reply) = process.receive(done, within: 5000)
  assert #(first, second, renewed)
    == #(Ok(None), Ok(None), #(200, "{\"state\":\"running\"}"))
  let assert #(200, _) = reply
  assert inspect(worker.id, 0, 60)
    == Ok(Some(progress.Warning("answer", "no_progress")))
  assert payer == Ok(Some(warning))
  assert inspect(lead.id, 60, 60) == Ok(Some(warning))
  assert usage_requests.of_turns(db, [lead.id]) == Ok([worker.id <> "/model-1"])
}
