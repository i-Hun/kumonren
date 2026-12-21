import exchange
import gleam/int
import gleam/io
import probe
import runtime

pub fn main() {
  probe.reset()
  let rt = runtime.start()
  let assert Ok(alice) =
    runtime.bind(rt, runtime.BindRequest("alice", "analyst", "personal", 600))
  let assert Ok(team) =
    runtime.bind(
      rt,
      runtime.BindRequest("team-beta", "review-agent", "team", 600),
    )
  let assert Ok(a) =
    runtime.start_agent(rt, alice, "analyst", "personal", "", [])
  let assert Ok(b) =
    runtime.start_agent(rt, team, "review-agent", "team", "beta", ["alice"])
  let question = "sum 12, 7 and 3"
  let assert Ok(runtime.Answer(answer)) =
    exchange.ask(
      a,
      alice,
      b,
      team,
      exchange.AskRequest(question, "demo-call", "", ""),
    )
  let assert "22" = answer
  io.println("A -> Exchange -> B: " <> question)
  io.println("B -> A: " <> answer)
  let assert Error(runtime.Denied) =
    exchange.private_steps(b, alice, "demo-call")
  io.println("A denied private planner access")
  let before = probe.counts()
  let forged = runtime.session_from_token(runtime.session_token(alice) <> "00")
  let assert Error(runtime.Denied) =
    exchange.ask(
      a,
      forged,
      b,
      team,
      exchange.AskRequest("sum 1 and 2", "forged-demo", "", ""),
    )
  let after = probe.counts()
  assert before == after
  io.println(
    "Forged session denied; side records unchanged: calls="
    <> int.to_string(after.calls)
    <> " runs="
    <> int.to_string(after.runs)
    <> " inbox="
    <> int.to_string(after.inbox)
    <> " charges="
    <> int.to_string(after.charges),
  )
  let info_probe = fn() {
    let info_start = probe.now_ms()
    let assert Ok(info) = exchange.agent_info(team, "review-agent")
    let info_ms = probe.now_ms() - info_start
    let assert Error(runtime.Busy) =
      exchange.ask(
        a,
        alice,
        b,
        team,
        exchange.AskRequest("sum 8 and 9", "demo-race-second", "", ""),
      )
    #(info, info_ms)
  }
  let assert #(Ok(runtime.Answer("7")), Ok(#(info, info_ms))) =
    probe.while_executing(
      a,
      alice,
      b,
      team,
      "sum 3 and 4",
      "demo-race-first",
      info_probe,
    )
  assert info.busy
  io.println(
    "While B executed demo-race-first (answer 7), info(B) busy=true "
    <> int.to_string(info_ms)
    <> " ms, second concurrent ask demo-race-second -> Busy",
  )
  let assert Ok(rev1) =
    runtime.bind(rt, runtime.BindRequest("rev-1", "board", "review", 600))
  let assert Ok(rev2) =
    runtime.bind(rt, runtime.BindRequest("rev-2", "board", "review", 600))
  probe.create_card(
    "card-revoke-demo",
    "revoke-demo",
    "sum 4 and 6",
    "rev-1",
    [],
  )
  let assert Ok(runtime.Answer("10")) =
    exchange.ask(
      a,
      alice,
      b,
      team,
      exchange.AskRequest("sum 4 and 6", "revoke-demo", "", ""),
    )
  let assert Ok(exchange.Review(old_id, 1, _, "rev-1", "requested", v1)) =
    exchange.review_read(rev1, "review-card-revoke-demo-1")
  let assert Ok(#(2, _v2)) =
    exchange.change_reviewer(alice, "card-revoke-demo", rev2, v1)
  let assert Error(runtime.Stale) = exchange.review_read(rev1, old_id)
  let assert Error(runtime.Stale) = exchange.card_view(rev1, "card-revoke-demo")
  let assert Error(runtime.Stale) =
    exchange.events_view(rev1, "card-revoke-demo", 0)
  let assert Error(runtime.Stale) =
    exchange.stream_view(rev1, "card-revoke-demo", 0)
  let assert Error(runtime.Stale) =
    exchange.range_view(rev1, "card-revoke-demo", 0, 2)
  let assert Ok([]) = exchange.list_view(rev1)
  let assert Ok(exchange.ScopedCounts(0, 0, 0, 0, 0, 0, 0, 0, 0)) =
    exchange.counts_view(rev1)
  io.println(
    "Old reviewer denied after reviewer change: link=stale card=stale events=stale sse=stale range=stale list=empty reviews=0",
  )
  runtime.stop(rt)
  io.println(
    "PASS demo: application slice delegation, denial, forged session rejection, reviewer revocation",
  )
}
