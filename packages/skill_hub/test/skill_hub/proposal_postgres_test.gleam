//// Proposals on a real PostgreSQL together with the registry. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import pog
import registry
import skill_erasure
import skill_hub.{Decline, Take}
import skill_hub/database
import skill_hub/database/sql
import skill_hub/domain

fn share(
  store: skill_hub.Store,
  owner: String,
  with: String,
  grant: skill_hub.Grant,
  seen: Int,
) -> Nil {
  let assert Ok(registry.Done) =
    skill_hub.change_access(
      store,
      scopes: [owner],
      scope: owner,
      name: "month-report",
      with:,
      grant:,
      seen:,
      person: "ann",
    )
  Nil
}

/// The files of the owner with one more note, in the order of their paths.
fn changed(owner: String, note: String) -> List(skill_hub.File) {
  [skill_hub.File("docs/note.md", note), ..database.skill(owner)]
  |> list.sort(fn(a, b) { string.compare(a.path, b.path) })
}

fn propose(
  store: skill_hub.Store,
  owner: String,
  from: String,
  id: String,
  note: String,
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.propose(
    store,
    scopes: [from],
    using: [from],
    from:,
    scope: owner,
    name: "month-report",
    id:,
    base: 1,
    files: changed(owner, note),
    note:,
    person: "eve",
  )
}

fn decide(
  store: skill_hub.Store,
  scope: String,
  id: String,
  decision: skill_hub.Decision,
  person: String,
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.decide_proposal(store, scopes: [scope], id:, decision:, person:)
}

/// The id and the end of every proposal that this scope sees.
fn seen(
  store: skill_hub.Store,
  scope: String,
) -> List(#(String, option.Option(Result(Int, domain.Declined)))) {
  let assert Ok(found) =
    skill_hub.list_proposals(store, scopes: [scope], using: [scope])
  list.map(found, fn(proposal) {
    #(proposal.id, option.map(proposal.decided, fn(decided) { decided.result }))
  })
}

fn states(database: pog.Connection, scope: String) -> List(registry.State) {
  let assert Ok(history) =
    registry.read_history(
      registry.postgres(database),
      scopes: [scope],
      record: database.record(scope),
    )
  list.map(history.versions, fn(version) { version.state })
}

fn absent() -> Result(a, skill_hub.Refusal) {
  Error(skill_hub.Refused(registry.NotFound))
}

/// A skill in use, shared with another team.
fn shared(database: pog.Connection) -> #(skill_hub.Store, String, String) {
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other = database.fresh()
  database.in_use(database, owner)
  share(store, owner, other, skill_hub.given, 0)
  #(store, owner, other)
}

pub fn a_proposal_becomes_the_draft_of_the_owner_test() -> Nil {
  use database <- database.with_db
  let #(store, owner, other) = shared(database)
  let id = other <> "/1"
  assert propose(store, owner, other, id, "a") == Ok(registry.Done)
  assert propose(store, owner, other, id, "a") == Ok(registry.Repeated)
  assert propose(store, owner, other, id, "b")
    == Error(skill_hub.ProposalIdReused)
  // Nothing of the owner has changed yet.
  assert states(database, owner) == [registry.Published]
  assert #(seen(store, owner), seen(store, other))
    == #([#(id, None)], [#(id, None)])

  let assert Ok(#(proposal, files)) =
    skill_hub.read_proposal(store, scopes: [owner], using: [owner], id:)
  assert #(proposal.from, proposal.base, proposal.note, proposal.proposed_by)
    == #(other, 1, "a", "eve")
  assert files == changed(owner, "a")

  assert decide(store, owner, id, Take(2), "ann") == Ok(registry.Done)
  assert decide(store, owner, id, Take(2), "ann") == Ok(registry.Repeated)
  assert decide(store, owner, id, Decline("No."), "ann")
    == Error(skill_hub.AlreadyDecided)
  assert states(database, owner) == [registry.Published, registry.Draft]
  assert database.inspect(store, owner, 2).files == files
  assert seen(store, other) == [#(id, Some(Ok(2)))]
}

pub fn a_declined_proposal_leaves_the_skill_as_it_is_test() -> Nil {
  use database <- database.with_db
  let #(store, owner, other) = shared(database)
  let id = other <> "/1"
  let assert Ok(_) = propose(store, owner, other, id, "a")
  assert decide(store, owner, id, Decline("Not now."), "ann")
    == Ok(registry.Done)
  assert decide(store, owner, id, Take(2), "ann")
    == Error(skill_hub.AlreadyDecided)
  assert states(database, owner) == [registry.Published]
  assert seen(store, other) == [#(id, Some(Error(domain.Declined("Not now."))))]
}

pub fn a_draft_that_stands_keeps_the_proposal_open_test() -> Nil {
  use database <- database.with_db
  let #(store, owner, other) = shared(database)
  let id = other <> "/1"
  let assert Ok(_) = propose(store, owner, other, id, "a")
  let assert Ok(_) = database.save(store, owner, 2, changed(owner, "own work"))
  assert decide(store, owner, id, Take(2), "ann")
    == Error(skill_hub.Refused(registry.DraftExists(2)))
  assert decide(store, owner, id, Take(7), "ann")
    == Error(skill_hub.Refused(registry.DraftExists(2)))
  assert seen(store, owner) == [#(id, None)]
  assert database.inspect(store, owner, 2).files == changed(owner, "own work")
}

pub fn strangers_see_and_decide_nothing_test() -> Nil {
  use database <- database.with_db
  let #(store, owner, other) = shared(database)
  let third = database.fresh()
  let id = other <> "/1"
  assert propose(store, owner, third, id, "a") == absent()
  let assert Ok(_) = propose(store, owner, other, id, "a")
  assert seen(store, third) == []
  assert skill_hub.read_proposal(store, scopes: [third], using: [third], id:)
    == absent()
  assert decide(store, third, id, Take(2), "eve") == absent()
  // The team that proposes does not decide either.
  assert decide(store, other, id, Take(2), "eve") == absent()
  assert decide(store, other, id, Decline("No."), "eve") == absent()
  assert seen(store, owner) == [#(id, None)]
  assert states(database, owner) == [registry.Published]
}

/// Everyone may use a skill that `everyone` owns or got, as with `company`, and
/// proposes from a scope of their own.
pub fn a_colleague_proposes_without_a_share_of_their_own_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let #(everyone, eve, bob) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  let team = database.fresh()
  database.in_use(database, everyone)
  database.in_use(database, team)
  share(store, team, everyone, skill_hub.given, 0)
  let visible = fn(who) {
    let assert Ok(found) =
      skill_hub.list_proposals(store, scopes: [who], using: [who, everyone])
    list.map(found, fn(proposal) {
      let assert Ok(#(same, _)) =
        skill_hub.read_proposal(
          store,
          scopes: [who],
          using: [who, everyone],
          id: proposal.id,
        )
      assert same == proposal
      proposal.scope
    })
  }
  list.each([everyone, team], fn(owner) {
    let assert Ok(registry.Done) =
      skill_hub.propose(
        store,
        scopes: [eve],
        using: [eve, everyone],
        from: eve,
        scope: owner,
        name: "month-report",
        id: owner <> "/" <> eve,
        base: 1,
        files: changed(owner, "a"),
        note: "a",
        person: "eve",
      )
  })
  assert visible(eve) == [everyone, team]
  // To use a skill together opens no proposal of a colleague.
  assert visible(bob) == []
  assert skill_hub.read_proposal(
      store,
      scopes: [bob],
      using: [bob, everyone],
      id: everyone <> "/" <> eve,
    )
    == absent()
  assert visible(everyone) == [everyone]
  share(store, team, everyone, skill_hub.not_given, 1)
  assert visible(eve) == [everyone]
}

pub fn without_access_a_team_loses_its_proposals_from_sight_test() -> Nil {
  use database <- database.with_db
  let #(store, owner, other) = shared(database)
  let id = other <> "/1"
  let assert Ok(_) = propose(store, owner, other, id, "a")
  share(store, owner, other, skill_hub.not_given, 1)
  assert seen(store, other) == []
  assert skill_hub.read_proposal(store, scopes: [other], using: [other], id:)
    == absent()
  assert propose(store, owner, other, other <> "/2", "b") == absent()
  // The owner still has it.
  assert seen(store, owner) == [#(id, None)]
  assert decide(store, owner, id, Take(2), "ann") == Ok(registry.Done)
}

pub fn of_two_decisions_at_once_one_counts_test() -> Nil {
  use database <- database.with_db
  let #(store, owner, other) = shared(database)
  let id = other <> "/1"
  let assert Ok(_) = propose(store, owner, other, id, "a")
  let answers =
    database.at_once([
      fn() { decide(store, owner, id, Take(2), "ann") },
      fn() { decide(store, owner, id, Decline("No."), "bob") },
    ])
  let expected = case answers {
    [Ok(registry.Done), Error(skill_hub.AlreadyDecided)] -> #(Ok(2), 2)
    [Error(skill_hub.AlreadyDecided), Ok(registry.Done)] -> #(
      Error(domain.Declined("No.")),
      1,
    )
    _ -> #(Error(domain.Declined("both or none")), 0)
  }
  assert seen(store, owner) == [#(id, Some(expected.0))]
  assert list.length(states(database, owner)) == expected.1
}

pub fn of_two_proposals_at_once_one_becomes_the_draft_test() -> Nil {
  use database <- database.with_db
  let #(store, owner, other) = shared(database)
  let first = other <> "/1"
  let second = other <> "/2"
  let assert Ok(_) = propose(store, owner, other, first, "a")
  let assert Ok(_) = propose(store, owner, other, second, "b")
  let answers =
    database.at_once([
      fn() { decide(store, owner, first, Take(2), "ann") },
      fn() { decide(store, owner, second, Take(2), "bob") },
    ])
  let refused = Error(skill_hub.Refused(registry.DraftExists(2)))
  let taken = case answers {
    [Ok(registry.Done), error] if error == refused -> [Some(Ok(2)), None]
    [error, Ok(registry.Done)] if error == refused -> [None, Some(Ok(2))]
    _ -> []
  }
  assert list.map(seen(store, owner), fn(proposal) { proposal.1 }) == taken
}

/// The draft is written, the mark on the proposal waits, and the caller dies.
pub fn a_crash_while_taking_leaves_nothing_test() -> Nil {
  use database <- database.with_db
  let #(store, owner, other) = shared(database)
  let id = other <> "/1"
  let assert Ok(_) = propose(store, owner, other, id, "a")
  let locked: Subject(Subject(Nil)) = process.new_subject()
  process.spawn(fn() {
    pog.transaction(database, fn(transaction) {
      let assert Ok(_) = sql.hold_decisions(transaction)
      let release: Subject(Nil) = process.new_subject()
      process.send(locked, release)
      let assert Ok(Nil) = process.receive(release, within: 5000)
      Ok(Nil)
    })
  })
  let assert Ok(release) = process.receive(locked, within: 5000)
  let answer = process.new_subject()
  let caller =
    process.spawn_unlinked(fn() {
      process.send(answer, decide(store, owner, id, Take(2), "ann"))
    })
  assert process.receive(answer, within: 500) == Error(Nil)
  process.kill(caller)
  process.sleep(100)
  process.send(release, Nil)
  assert states(database, owner) == [registry.Published]
  assert seen(store, owner) == [#(id, None)]
  assert decide(store, owner, id, Take(2), "ann") == Ok(registry.Done)
}

pub fn the_table_keeps_texts_and_decisions_test() -> Nil {
  use database <- database.with_db
  let #(store, owner, other) = shared(database)
  let id = other <> "/1"
  let assert Ok(_) = propose(store, owner, other, id, "a")
  let assert Error(pog.PostgresqlError(..)) = sql.change_proposal(database, id)
  let assert Ok(_) = decide(store, owner, id, Decline("No."), "ann")
  let assert Error(pog.PostgresqlError(..)) = sql.reopen_proposal(database, id)
  assert seen(store, owner) == [#(id, Some(Error(domain.Declined("No."))))]
  // Only erasure takes a proposal away.
  let assert Ok([_]) = skill_erasure.scope(database, owner)
  assert seen(store, owner) == []
}
