//// Both decisions about work without a browser, for every answer of the provider.

import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import people/ask_provider/handler
import people/domain
import people/fake
import people/ports
import people/vault

/// A person whose last word of the provider is so many seconds old, none after
/// a refusal.
type Case {
  Case(
    person: domain.Person,
    standing: domain.Standing,
    vouched: Option(Int),
    grant: ports.Grant,
    /// What another caller did, if one came first.
    before: Option(ports.Turn),
    provider: Option(String),
    answer: Result(ports.Confirmed, ports.ProviderError),
  )
}

const ada =
  Case(
    person: fake.person,
    standing: domain.Admitted,
    vouched: Some(5000),
    grant: ports.Given,
    before: None,
    provider: Some(fake.issuer),
    answer: Ok(ports.Confirmed("subject-1", "Ada", None, Some("token-2"))),
  )

type Outcome {
  Outcome(
    start: Result(handler.Start, handler.Refusal),
    go_on: Result(Bool, handler.Refusal),
    calls: List(String),
  )
}

/// Both decisions, each from the same beginning, and the calls of the first one
/// that changed something.
fn decide(given: Case) -> Outcome {
  decide_with(given, fn(store) { store })
}

fn decide_with(given: Case, change: fn(ports.Store) -> ports.Store) -> Outcome {
  let #(start, calls) = run(given, change, handler.may_start)
  let #(go_on, _) = run(given, change, handler.may_go_on)
  Outcome(start:, go_on:, calls:)
}

fn run(
  given: Case,
  change: fn(ports.Store) -> ports.Store,
  decision: fn(ports.Store, Option(ports.Provider), String) -> answer,
) -> #(answer, List(String)) {
  let calls = process.new_subject()
  let vouched = process.new_subject()
  process.send(vouched, given.vouched)
  let provider = fake.provider(calls, given.answer)
  let assert Ok(sealed) = vault.seal(provider.vault, given.person.id, "token-1")
  let put = fn(call, value) {
    process.send(calls, call)
    let _ = process.receive(vouched, 0)
    process.send(vouched, value)
    Ok(Nil)
  }
  let grants =
    ports.Grants(
      ..fake.grants(calls),
      read: fn(_) { Ok(given.grant) },
      take_turn: fn(_, _) {
        process.send(calls, "take_turn")
        Ok(option.unwrap(given.before, ports.Taken(sealed)))
      },
      renew: fn(id, sealed) {
        let assert Ok(token) = vault.open(provider.vault, id, sealed)
        put("renew " <> token, Some(0))
      },
      refuse: fn(_, refused) {
        assert refused == sealed
        put("refuse", None)
      },
    )
  let store =
    ports.Store(..fake.store(calls), grants:, read_person: fn(_) {
      let assert Ok(age) = process.receive(vouched, 0)
      process.send(vouched, age)
      Ok(Some(fake.known(given.person, given.standing, age)))
    })
    |> change
  let provider =
    option.map(given.provider, fn(issuer) {
      ports.Provider(..provider, issuer:)
    })
  #(decision(store, provider, given.person.id), fake.calls(calls))
}

const asked = ["take_turn", "refresh token-1 of subject-1"]

pub fn a_fresh_word_needs_no_question_test() -> Nil {
  let fresh = Case(..ada, vouched: Some(299))
  assert decide(fresh) == Outcome(Ok(handler.MayStart), Ok(True), [])
  // At the limit of the ADR it is not fresh.
  assert decide(Case(..ada, vouched: Some(300))).calls != []
}

pub fn a_yes_makes_the_word_fresh_and_keeps_the_new_token_test() -> Nil {
  let calls = list.append(asked, ["renew token-2"])
  assert decide(ada) == Outcome(Ok(handler.MayStart), Ok(True), calls)
  // Also after ten hours and more, and after an earlier refusal.
  assert decide(Case(..ada, vouched: Some(1_000_000))).start
    == Ok(handler.MayStart)
  assert decide(Case(..ada, vouched: None))
    == Outcome(Ok(handler.MayStart), Ok(True), calls)
}

pub fn a_provider_without_a_new_token_keeps_the_old_one_test() -> Nil {
  assert decide(Case(..ada, answer: Ok(fake.confirmed(None)))).calls
    == list.append(asked, ["renew token-1"])
}

pub fn a_no_starts_nothing_and_stops_open_work_test() -> Nil {
  use error <- list.each([
    ports.Denied("invalid_grant"),
    ports.Untrusted("sub_invalid"),
  ])
  assert decide(Case(..ada, answer: Error(error)))
    == Outcome(
      Error(handler.NotSignedIn),
      Ok(False),
      list.append(asked, ["refuse"]),
    )
}

pub fn silence_starts_nothing_and_stops_nothing_test() -> Nil {
  let silent = Case(..ada, answer: Error(ports.Unanswered("timeout")))
  assert decide(silent)
    == Outcome(
      Ok(handler.NoAnswer("timeout")),
      Ok(True),
      list.append(asked, ["silent"]),
    )
  // The old word holds for ten hours and no longer.
  assert decide(Case(..silent, vouched: Some(domain.vouched_limit))).go_on
    == Ok(False)
}

pub fn a_question_of_somebody_else_is_neither_yes_nor_silence_test() -> Nil {
  let busy = Case(..ada, before: Some(ports.Busy))
  assert decide(busy) == Outcome(Ok(handler.AskAgain), Ok(True), ["take_turn"])
  assert decide(Case(..busy, vouched: None)).start == Ok(handler.AskAgain)
}

pub fn the_silence_of_a_moment_ago_is_no_answer_test() -> Nil {
  let paused = Case(..ada, before: Some(ports.Paused))
  let assert Outcome(Ok(handler.NoAnswer(_)), Ok(True), ["take_turn"]) =
    decide(paused)
  Nil
}

/// The other caller got its answer while this one was refused the turn.
pub fn the_answer_of_somebody_else_counts_test() -> Nil {
  let words = process.new_subject()
  list.each([Some(5000), Some(1), Some(5000), Some(1)], process.send(words, _))
  let outcome =
    decide_with(Case(..ada, before: Some(ports.Busy)), fn(store) {
      ports.Store(..store, read_person: fn(_) {
        let assert Ok(age) = process.receive(words, 0)
        Ok(Some(fake.known(fake.person, domain.Admitted, age)))
      })
    })
  assert outcome.start == Ok(handler.MayStart)
}

pub fn without_a_grant_only_an_open_browser_vouches_test() -> Nil {
  use grant <- list.each([ports.Absent, ports.Withdrawn])
  let without = Case(..ada, grant:)
  assert decide(Case(..without, vouched: Some(domain.confirm_limit - 1)))
    == Outcome(Ok(handler.MayStart), Ok(True), [])
  assert decide(Case(..without, vouched: Some(domain.confirm_limit)))
    == Outcome(Error(handler.NotSignedIn), Ok(True), [])
  assert decide(Case(..without, vouched: None))
    == Outcome(Error(handler.NotSignedIn), Ok(False), [])
}

pub fn an_administrator_wins_over_everything_test() -> Nil {
  use vouched <- list.each([Some(0), Some(5000), None])
  assert decide(Case(..ada, standing: domain.ShutOut, vouched:))
    == Outcome(Error(handler.Disabled), Ok(False), [])
}

pub fn whoever_waits_is_treated_like_somebody_shut_out_test() -> Nil {
  use vouched <- list.each([Some(0), Some(5000), None])
  assert decide(Case(..ada, standing: domain.Waiting, vouched:))
    == Outcome(Error(handler.Disabled), Ok(False), [])
}

pub fn the_local_user_needs_no_provider_test() -> Nil {
  let local = domain.Person("local", "local", "local", "Local user")
  let alone = Case(..ada, person: local, grant: ports.Absent, provider: None)
  assert decide(alone) == Outcome(Ok(handler.MayStart), Ok(True), [])
}

/// The token of one provider is never sent to another.
pub fn another_provider_is_not_asked_test() -> Nil {
  use provider <- list.each([None, Some("https://other.example")])
  assert decide(Case(..ada, provider:, vouched: Some(400)))
    == Outcome(Error(handler.NotSignedIn), Ok(True), [])
}

pub fn nobody_is_not_signed_in_test() -> Nil {
  let nobody = fn(store) {
    ports.Store(..store, read_person: fn(_) { Ok(None) })
  }
  assert decide_with(ada, nobody)
    == Outcome(Error(handler.NotSignedIn), Ok(False), [])
}

/// A grant that the hub cannot open is as good as none.
pub fn a_changed_secret_loses_the_grant_test() -> Nil {
  let foreign = fn(store: ports.Store) {
    let assert Ok(sealed) =
      vault.seal(vault.vault("an older secret"), fake.person.id, "token-1")
    let grants =
      ports.Grants(..store.grants, take_turn: fn(_, _) {
        Ok(ports.Taken(sealed))
      })
    ports.Store(..store, grants:)
  }
  assert decide_with(Case(..ada, vouched: Some(400)), foreign)
    == Outcome(Ok(handler.MayStart), Ok(True), ["lose_grant"])
  assert decide_with(ada, foreign).start == Error(handler.NotSignedIn)
}

pub fn no_answer_of_the_database_is_neither_test() -> Nil {
  let nothing = handler.Store(ports.StoreUnavailable)
  use change <- list.each([
    fn(store) {
      ports.Store(..store, read_person: fn(_) { Error(ports.StoreUnavailable) })
    },
    fn(store: ports.Store) {
      let grants =
        ports.Grants(..store.grants, read: fn(_) {
          Error(ports.StoreUnavailable)
        })
      ports.Store(..store, grants:)
    },
    fn(store: ports.Store) {
      let grants =
        ports.Grants(..store.grants, take_turn: fn(_, _) {
          Error(ports.StoreUnavailable)
        })
      ports.Store(..store, grants:)
    },
    fn(store: ports.Store) {
      let grants =
        ports.Grants(..store.grants, renew: fn(_, _) {
          Error(ports.StoreUnavailable)
        })
      ports.Store(..store, grants:)
    },
  ])
  let outcome = decide_with(ada, change)
  assert outcome.start == Error(nothing)
  assert outcome.go_on == Error(nothing)
}
