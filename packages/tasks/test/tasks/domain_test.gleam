//// The whole transition table: every status, actor, event and fact.

import gleam/list
import tasks/domain.{
  type Actor, type Event, type Facts, type Status, Accept, Block, Blocked,
  Cancel, Cancelled, Claim, Done, Facts, Finish, LeaseExpired, NotAllowed, Owner,
  ParentAdded, ParentsFinished, Ready, Release, Review, Running, SendBack,
  System, Todo, Unblock, Worker,
}

const statuses = [Todo, Ready, Running, Blocked, Review, Done, Cancelled]

const actors = [Owner, Worker, System]

const events = [
  ParentsFinished,
  ParentAdded,
  LeaseExpired,
  Claim,
  Release,
  Block,
  Finish,
  Unblock,
  Accept,
  SendBack,
  Cancel,
]

fn all_facts() -> List(Facts) {
  use unfinished_parents <- list.flat_map([True, False])
  use review_required <- list.map([True, False])
  Facts(unfinished_parents:, review_required:)
}

/// Every allowed move, written out. What is not here is refused.
fn allowed(
  status: Status,
  actor: Actor,
  event: Event,
  facts: Facts,
) -> Result(Status, domain.Refusal) {
  let waiting = case facts.unfinished_parents {
    True -> Todo
    False -> Ready
  }
  case status, actor, event {
    Todo, System, ParentsFinished if !facts.unfinished_parents -> Ok(Ready)
    Ready, System, ParentAdded if facts.unfinished_parents -> Ok(Todo)
    Running, System, LeaseExpired -> Ok(Ready)
    Ready, Worker, Claim -> Ok(Running)
    Running, Worker, Release -> Ok(Ready)
    Running, Worker, Block -> Ok(Blocked)
    Running, Worker, Finish if facts.review_required -> Ok(Review)
    Running, Worker, Finish -> Ok(Done)
    Blocked, Owner, Unblock -> Ok(waiting)
    Review, Owner, Accept -> Ok(Done)
    Review, Owner, SendBack -> Ok(waiting)
    Todo, Owner, Cancel
    | Ready, Owner, Cancel
    | Running, Owner, Cancel
    | Blocked, Owner, Cancel
    | Review, Owner, Cancel
    -> Ok(Cancelled)
    _, _, _ -> Error(NotAllowed)
  }
}

pub fn every_status_actor_and_event_test() -> Nil {
  use status <- list.each(statuses)
  use actor <- list.each(actors)
  use event <- list.each(events)
  use facts <- list.each(all_facts())
  assert #(
      status,
      actor,
      event,
      facts,
      domain.transition(status, actor, event, facts),
    )
    == #(status, actor, event, facts, allowed(status, actor, event, facts))
}
