import exchange
import gleam/io
import probe
import runtime

pub fn main() {
  probe.reset()
  let rt = runtime.start()
  let alice = runtime.bind(rt, "alice")
  let team = runtime.bind(rt, "team-beta")
  let a = runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  let b =
    runtime.start_agent(rt, team, "review-agent", "team", "beta", [
      "alice",
    ])
  let question = "sum 12, 7 and 3"
  let assert Ok(runtime.Answer(answer)) =
    exchange.ask(a, b, question, "demo-call")
  let assert "22" = answer
  io.println("A -> Exchange -> B: " <> question)
  io.println("B -> A: " <> answer)
  let assert Error(runtime.Denied) =
    exchange.private_steps(b, alice, "demo-call")
  io.println("A denied private planner access")
  runtime.stop(rt)
  io.println("PASS demo: application slice delegation and denial")
}
