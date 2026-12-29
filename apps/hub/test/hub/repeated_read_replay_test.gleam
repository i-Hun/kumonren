import agent_loop as loop
import gleam/json
import gleam/list
import gleam/option.{None}
import hub/replay/run
import hub/replay_examples as examples

pub fn replay_matches_the_raw_results_of_repeated_reads_test() -> Nil {
  let tools = [loop.shared_tool("read_result", "Read a page", json.object([]))]
  let config = loop.turn_config(tools, 2, 0, 0)
  let ids = ["a", "b", "c"]
  let calls = list.map(ids, loop.tool_call(_, "read_result", "{}"))
  let answer = loop.assistant_message("", "", calls)
  let results = list.map(ids, loop.tool_result_message(_, "page", None))
  let done = loop.assistant_message("done", "", [])
  let steps = [
    run.Ask(1, 0, loop.completion("", "", calls, loop.tool_use)),
    run.Save([loop.said(answer)], [answer]),
    run.Save(list.map(ids, loop.dispatched), []),
    run.Execute(calls, list.map(ids, loop.returned(_, "page"))),
    run.Save(list.map(results, loop.said), results),
    run.Ask(2, 0, loop.completion("done", "", [], loop.stopped)),
    run.Save([loop.said(done)], [done]),
  ]
  assert run.verify(
      [loop.user_message("read")],
      config,
      [],
      steps,
      examples.done,
    )
    == Ok(run.Finished)
}
