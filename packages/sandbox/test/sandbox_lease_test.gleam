//// The election over a cluster in memory, which the test can cut off.

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import sandbox/kubernetes/lease.{type Cluster, type Seen, Cluster, Seen, Unclear}
import sandbox_lease.{Pace}

type Ask {
  Read(Subject(Option(Seen)))
  Write(Option(Seen), String, Subject(Result(Seen, lease.Unclear)))
  Mark(String, Bool, Subject(Nil))
  Marked(Subject(Dict(String, Bool)))
}

type State {
  State(seen: Option(Seen), writes: Int, marked: Dict(String, Bool))
}

const pace = Pace(free_ms: 400, give_up_ms: 200, every_ms: 20)

fn started() -> Subject(Ask) {
  let assert Ok(cluster) =
    actor.new(State(None, 0, dict.new()))
    |> actor.on_message(fn(state: State, ask) {
      case ask {
        Read(reply) -> {
          process.send(reply, state.seen)
          actor.continue(state)
        }
        Write(before, holder, reply) if before == state.seen -> {
          let seen = Seen(int.to_string(state.writes + 1), holder)
          process.send(reply, Ok(seen))
          actor.continue(
            State(..state, seen: Some(seen), writes: state.writes + 1),
          )
        }
        Write(_, _, reply) -> {
          process.send(reply, Error(Unclear))
          actor.continue(state)
        }
        Mark(pod, active, reply) -> {
          process.send(reply, Nil)
          actor.continue(
            State(..state, marked: dict.insert(state.marked, pod, active)),
          )
        }
        Marked(reply) -> {
          process.send(reply, state.marked)
          actor.continue(state)
        }
      }
    })
    |> actor.start
  cluster.data
}

fn to(cluster: Subject(Ask), reached: fn() -> Bool) -> Cluster {
  Cluster(
    read: fn() { over(reached, fn() { process.call(cluster, 1000, Read) }) },
    write: fn(before, holder) {
      over(reached, fn() {
        process.call(cluster, 1000, Write(before, holder, _))
      })
      |> result.flatten
    },
    mark: fn(pod, active) {
      over(reached, fn() { process.call(cluster, 1000, Mark(pod, active, _)) })
    },
  )
}

fn over(reached: fn() -> Bool, ask: fn() -> a) -> Result(a, lease.Unclear) {
  case reached() {
    True -> Ok(ask())
    False -> Error(Unclear)
  }
}

type Told {
  Won(String, sandbox_lease.Held)
  Lost(String)
}

fn launcher(cluster: Cluster, pod: String, told: Subject(Told)) -> process.Pid {
  process.spawn_unlinked(fn() {
    let stand = sandbox_lease.over(cluster, pod, pace)
    sandbox_lease.retire(stand)
    let held = sandbox_lease.win(stand, fn() { process.send(told, Lost(pod)) })
    process.send(told, Won(pod, held))
    process.sleep_forever()
  })
}

fn active(cluster: Subject(Ask), pod: String) -> Result(Bool, Nil) {
  process.call(cluster, 1000, Marked) |> dict.get(pod)
}

pub fn a_second_launcher_waits_and_takes_the_place_of_a_dead_one_test() -> Nil {
  let cluster = started()
  let told = process.new_subject()
  let first = launcher(to(cluster, fn() { True }), "a", told)
  let assert Ok(Won("a", _)) = process.receive(told, 1000)
  launcher(to(cluster, fn() { True }), "b", told)
  // Far longer than the lease lasts: it is renewed.
  assert process.receive(told, 1000) == Error(Nil)
  assert active(cluster, "a") == Ok(True)
  assert active(cluster, "b") == Ok(False)
  process.kill(first)
  assert process.receive(told, 200) == Error(Nil)
  let assert Ok(Won("b", _)) = process.receive(told, 1000)
  assert active(cluster, "a") == Ok(False)
  assert active(cluster, "b") == Ok(True)
}

pub fn a_launcher_that_cannot_renew_ends_before_another_works_test() -> Nil {
  let cluster = started()
  let told = process.new_subject()
  let cut = process.new_name("lease_cut")
  // The first one is cut off once this name is taken.
  launcher(to(cluster, fn() { process.named(cut) == Error(Nil) }), "a", told)
  let assert Ok(Won("a", _)) = process.receive(told, 1000)
  launcher(to(cluster, fn() { True }), "b", told)
  let assert Ok(Nil) = process.register(process.self(), cut)
  let assert Ok(Lost("a")) = process.receive(told, 1000)
  let assert Ok(Won("b", _)) = process.receive(told, 1000)
  let assert Ok(Nil) = process.unregister(cut)
  Nil
}

pub fn a_stop_hands_the_lease_over_at_once_test() -> Nil {
  let cluster = started()
  let told = process.new_subject()
  launcher(to(cluster, fn() { True }), "a", told)
  let assert Ok(Won("a", held)) = process.receive(told, 1000)
  launcher(to(cluster, fn() { True }), "b", told)
  process.sleep(100)
  sandbox_lease.release(held)
  // The lease would last longer.
  let assert Ok(Won("b", _)) = process.receive(told, 200)
  assert active(cluster, "a") == Ok(False)
  // A release is no loss.
  assert process.receive(told, 400) == Error(Nil)
}

pub fn a_launcher_that_lost_its_lease_unseen_ends_test() -> Nil {
  let cluster = started()
  let told = process.new_subject()
  launcher(to(cluster, fn() { True }), "a", told)
  let assert Ok(Won("a", _)) = process.receive(told, 1000)
  let thief = fn() {
    let seen = process.call(cluster, 1000, Read)
    process.call(cluster, 1000, Write(seen, "c", _))
  }
  let assert Ok(_) = thief()
  assert process.receive(told, 150) == Ok(Lost("a"))
}
