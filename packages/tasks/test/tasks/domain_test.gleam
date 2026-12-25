//// The whole transition table: every status, actor, event and fact.

import gleam/list
import gleam/result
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
  use parents <- list.flat_map([domain.SomeUnfinished, domain.AllDone])
  use acceptance <- list.map([domain.NeedsReview, domain.NoReview])
  Facts(parents:, acceptance:)
}

/// Every allowed move, written out. What is not here is refused.
fn moves(facts: Facts) -> List(#(#(Status, Actor, Event), Status)) {
  let #(parents_change, waiting) = case facts.parents {
    domain.SomeUnfinished -> #(#(#(Ready, System, ParentAdded), Todo), Todo)
    domain.AllDone -> #(#(#(Todo, System, ParentsFinished), Ready), Ready)
  }
  let finished = case facts.acceptance {
    domain.NeedsReview -> Review
    domain.NoReview -> Done
  }
  [
    parents_change,
    #(#(Running, System, LeaseExpired), Ready),
    #(#(Ready, Worker, Claim), Running),
    #(#(Running, Worker, Release), Ready),
    #(#(Running, Worker, Block), Blocked),
    #(#(Running, Worker, Finish), finished),
    #(#(Blocked, Owner, Unblock), waiting),
    #(#(Review, Owner, Accept), Done),
    #(#(Review, Owner, SendBack), waiting),
    #(#(Todo, Owner, Cancel), Cancelled),
    #(#(Ready, Owner, Cancel), Cancelled),
    #(#(Running, Owner, Cancel), Cancelled),
    #(#(Blocked, Owner, Cancel), Cancelled),
    #(#(Review, Owner, Cancel), Cancelled),
  ]
}

fn allowed(
  status: Status,
  actor: Actor,
  event: Event,
  facts: Facts,
) -> Result(Status, domain.Refusal) {
  list.key_find(moves(facts), #(status, actor, event))
  |> result.replace_error(NotAllowed)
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
