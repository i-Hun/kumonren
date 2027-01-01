import gleam/erlang/process
import hub/leader

/// Losing the database before the election costs a hub nothing: it stands again.
pub fn a_hub_stands_for_election_until_it_wins_test() -> Nil {
  let tries = process.new_subject()
  let events = process.new_subject()
  process.spawn(fn() {
    leader.campaign(
      lead: fn() {
        let answer = process.new_subject()
        process.send(tries, answer)
        process.receive_forever(answer)
      },
      work: fn() {
        process.send(events, "work")
        Ok(Nil)
      },
      lost: fn() { process.send(events, "lost") },
    )
  })
  let assert Ok(first) = process.receive(tries, 1000)
  process.send(first, Error(Nil))
  let assert Ok(second) = process.receive(tries, 3000)
  assert process.receive(events, 0) == Error(Nil)
  process.send(second, Ok(Nil))
  assert process.receive(events, 1000) == Ok("work")
  // A leader does not stand again, and nothing is lost while it works.
  assert process.receive(tries, 1500) == Error(Nil)
  assert process.receive(events, 0) == Error(Nil)
}

/// The work of a former leader must not run beside that of its successor.
pub fn a_leader_whose_work_ended_gives_up_test() -> Nil {
  let events = process.new_subject()
  process.spawn(fn() {
    leader.campaign(
      lead: fn() { Ok(Nil) },
      work: fn() {
        process.spawn(fn() {
          process.sleep(50)
          process.kill(process.self())
        })
        Ok(Nil)
      },
      lost: fn() { process.send(events, "lost") },
    )
  })
  assert process.receive(events, 1000) == Ok("lost")
  process.spawn(fn() {
    leader.campaign(
      lead: fn() { Ok(Nil) },
      work: fn() { Error("not started") },
      lost: fn() { process.send(events, "failed") },
    )
  })
  assert process.receive(events, 1000) == Ok("failed")
}
