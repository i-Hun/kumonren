import durable_turns.{
  type Hub, type Request, Conflict, Denied, Fresh, Hold, Lost, Normal, Replay,
  Request, Rollback, RolledBack,
} as d
import gleam/io

@external(erlang, "probe_ffi", "snapshot")
fn snapshot() -> String

@external(erlang, "probe_ffi", "blocked")
fn blocked() -> Nil

fn send(hub: Hub, req: Request, mode: d.Mode) {
  let assert Ok(ticket) = d.submit(hub, req.owner, req, mode)
  ticket
}

fn turn(hub: Hub, req: Request) {
  d.await(send(hub, req, Normal))
}

fn isolated(hub: Hub, a: Request, b: Request) {
  let assert Error(Denied) = d.submit(hub, "bob", a, Normal)
  let assert Error(Denied) = d.submit(hub, "alice", b, Normal)
  let assert Replay("/red") = turn(hub, a)
  let assert Replay("/blue") = turn(hub, b)
}

pub fn main() {
  let h = d.start()
  let a = Request("alice", "a", "1", "red")
  let b = Request("bob", "a", "1", "blue")
  let first = send(h, a, Hold)
  d.held(first)
  let second = send(h, Request(..a, key: "2", payload: "two"), Normal)
  let assert Fresh("/green") =
    turn(h, Request(..a, agent: "b", payload: "green"))
  let assert Fresh("/blue") = turn(h, b)
  let assert True = d.pending(second)
  let assert "alice:b:1:/green:1,bob:a:1:/blue:1" = snapshot()
  d.release(first)
  let assert Fresh("/red") = d.await(first)
  let assert Fresh("/red/two") = d.await(second)
  isolated(h, a, b)
  let third = Request(..a, key: "3", payload: "three")
  let before = snapshot()
  let assert RolledBack = d.await(send(h, third, Rollback))
  let assert True = snapshot() == before
  let lost = send(h, third, Lost)
  d.held(lost)
  let committed = snapshot()
  let assert "alice:a:1:/red:1,alice:a:2:/red/two:1,alice:a:3:/red/two/three:1,alice:b:1:/green:1,bob:a:1:/blue:1" =
    committed
  d.kill(h)
  let assert True = d.pending(lost)
  let fresh = d.start()
  let assert False = fresh == h
  isolated(fresh, a, b)
  let assert Replay("/red/two/three") = turn(fresh, third)
  let assert True = committed == snapshot()
  let assert Fresh("/blue/bob2") =
    turn(fresh, Request(..b, key: "2", payload: "bob2"))
  let race = Request(..a, key: "4", payload: "race")
  let other = d.start()
  let winner = send(fresh, race, Hold)
  d.held(winner)
  let retry = send(other, race, Normal)
  blocked()
  d.release(winner)
  let assert Fresh("/red/two/three/race") = d.await(winner)
  let assert Replay("/red/two/three/race") = d.await(retry)
  let assert Conflict = turn(other, Request(..race, payload: "changed"))
  let assert "alice:a:1:/red:1,alice:a:2:/red/two:1,alice:a:3:/red/two/three:1,alice:a:4:/red/two/three/race:1,alice:b:1:/green:1,bob:a:1:/blue:1,bob:a:2:/blue/bob2:1" =
    snapshot()
  d.kill(other)
  d.kill(fresh)
  io.println("PASS")
}
