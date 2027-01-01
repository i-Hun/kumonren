//// Operator workflow for one person's reviewed Git distribution. Fetching is
//// outside PostgreSQL. The receipt and all changes commit together.

import agent_distribution as ledger
import erasure
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/agent_distribution/identity
import hub/agent_distribution/manifest.{type Distribution, type Entry}
import hub/agent_distribution/resources
import hub/agent_distribution/review.{type Change, Change}
import hub/clock
import hub/config
import hub/skill_source
import people
import pog
import storage

pub type Command {
  Preview(person: String, url: String, commit: String, reviewed: String)
  Apply(person: String, url: String, commit: String, approval: Option(String))
}

pub type Refusal {
  BadGitHosts
  PersonNotActive
  PersonUnreadable(people.Refusal)
  MissingApproval
  ApprovalChanged
  ReviewedContentMismatch
  Fetch(skill_source.Problem)
  Manifest(manifest.Refusal)
  DifferentDistribution
  CommitChanged
  Removal(kind: String, name: String)
  Resource(kind: String, name: String, refusal: resources.Refusal)
  NotStored(storage.Failure)
}

type Target {
  Target(person: String, url: String, commit: String)
}

type Base {
  Base(state: Option(ledger.State), erased_at: Int)
}

pub type ParseError {
  NotDistributionCommand
}

pub fn parse(arguments: List(String)) -> Result(Command, ParseError) {
  case arguments {
    ["agent-distribution", "preview", person, url, commit, "--reviewed", digest] ->
      Ok(Preview(person, url, commit, digest))
    ["agent-distribution", "apply", person, url, commit] ->
      Ok(Apply(person, url, commit, None))
    ["agent-distribution", "apply", person, url, commit, "--approve", token] ->
      Ok(Apply(person, url, commit, Some(token)))
    _ -> Error(NotDistributionCommand)
  }
}

pub fn command(
  database: pog.Connection,
  command: Command,
) -> Result(String, Refusal) {
  use hosts <- result.try(
    config.command_setting(skill_source.configured)
    |> result.replace_error(BadGitHosts),
  )
  run(database, skill_source.sources(hosts), command, clock.unix_seconds())
}

/// The fetch seam is the same one used by the normal skill importer.
pub fn run(
  database: pog.Connection,
  sources: skill_source.Sources,
  command: Command,
  now: Int,
) -> Result(String, Refusal) {
  case command {
    Apply(_, _, _, None) -> Error(MissingApproval)
    Preview(person, url, commit, reviewed) -> {
      use <- bool.guard(
        !identity.hex(reviewed, 64),
        Error(ReviewedContentMismatch),
      )
      let target = Target(person, url, commit)
      use distribution <- result.try(fetch(database, sources, target))
      use <- bool.guard(
        reviewed != distribution.reviewed,
        Error(ReviewedContentMismatch),
      )
      storage.snapshot(database, fn(snapshot) {
        use Nil <- result.try(active(snapshot, person, False))
        use base <- result.try(read_base(snapshot, target, distribution))
        use changes <- result.try(plan(base, distribution))
        use changes <- result.map(
          review.check(snapshot, person, changes, now, False)
          |> result.map_error(review_refused),
        )
        preview(target, distribution, base, changes)
      })
      |> result.map_error(NotStored)
      |> result.flatten
    }
    Apply(person, url, commit, Some(approval)) -> {
      use <- bool.guard(!identity.hex(approval, 64), Error(ApprovalChanged))
      let target = Target(person, url, commit)
      use distribution <- result.try(fetch(database, sources, target))
      use transaction <- storage.transaction(database, NotStored)
      use Nil <- result.try(
        ledger.hold(transaction, person) |> result.map_error(NotStored),
      )
      use Nil <- result.try(active(transaction, person, True))
      use base <- result.try(read_base(transaction, target, distribution))
      apply(transaction, target, distribution, base, approval, now)
    }
  }
}

fn fetch(
  database: pog.Connection,
  sources: skill_source.Sources,
  target: Target,
) -> Result(Distribution, Refusal) {
  use <- bool.guard(
    target.person != "local" && !identity.hex(target.person, 32),
    Error(PersonNotActive),
  )
  use <- bool.guard(
    string.code_unit_size(target.url) > 2048,
    Error(Fetch(skill_source.InvalidUrl)),
  )
  use Nil <- result.try(active(database, target.person, False))
  use bytes <- result.try(
    skill_source.fetch(sources, url: target.url, commit: target.commit)
    |> result.map_error(Fetch),
  )
  manifest.read(bytes) |> result.map_error(Manifest)
}

fn active(
  database: pog.Connection,
  person: String,
  lock: Bool,
) -> Result(Nil, Refusal) {
  let found = case lock {
    True -> people.lock_active(database, person_id: person)
    False -> people.is_active(people.postgres(database), person_id: person)
  }
  use active <- result.try(found |> result.map_error(PersonUnreadable))
  case active {
    True -> Ok(Nil)
    False -> Error(PersonNotActive)
  }
}

fn read_base(
  database: pog.Connection,
  target: Target,
  distribution: Distribution,
) -> Result(Base, Refusal) {
  use state <- result.try(
    ledger.find(database, target.person) |> result.map_error(NotStored),
  )
  use Nil <- result.try(case state {
    Some(state)
      if state.source != target.url || state.name != distribution.name
    -> Error(DifferentDistribution)
    Some(state)
      if state.commit == target.commit && state.reviewed != distribution.reviewed
    -> Error(CommitChanged)
    _ -> Ok(Nil)
  })
  use erased_at <- result.map(
    erasure.last_erased(database, erasure.Person(target.person))
    |> result.map_error(NotStored),
  )
  Base(state, option.unwrap(erased_at, 0))
}

fn plan(
  base: Base,
  distribution: Distribution,
) -> Result(List(Change), Refusal) {
  let managed = case base.state {
    Some(state) -> state.entries
    None -> []
  }
  use Nil <- result.try(
    case
      list.find(managed, fn(old) {
        !list.any(distribution.entries, matches(_, old))
      })
    {
      Ok(old) -> Error(Removal(old.kind, old.name))
      Error(Nil) -> Ok(Nil)
    },
  )
  Ok(
    list.map(distribution.entries, fn(entry) {
      let old = list.find(managed, matches(entry, _)) |> option.from_result
      Change(entry, old, removed: False)
    }),
  )
}

fn matches(entry: Entry, old: ledger.Entry) -> Bool {
  entry.name == old.name && manifest.kind(entry) == old.kind
}

fn review_refused(refusal: review.Refusal) -> Refusal {
  Resource(refusal.kind, refusal.name, refusal.problem)
}

fn apply(
  transaction: pog.Connection,
  target: Target,
  distribution: Distribution,
  base: Base,
  approval: String,
  now: Int,
) -> Result(String, Refusal) {
  let already = installed(target, base)
  case base.state {
    Some(state) if already && state.approval == approval ->
      Ok(applied("Already installed", distribution.name, state.revision))
    _ -> {
      use <- bool.guard(
        approval != approval_for(target, distribution, base),
        Error(ApprovalChanged),
      )
      use <- bool.guard(
        already,
        Ok(applied("Already installed", distribution.name, revision(base))),
      )
      use changes <- result.try(plan(base, distribution))
      use changes <- result.try(
        review.check(transaction, target.person, changes, now, True)
        |> result.map_error(review_refused),
      )
      use entries <- result.try(
        list.try_map(changes, fn(change) {
          case change.old {
            Some(old) if old.digest == change.entry.digest -> Ok(old)
            // The receipt keeps the removed schedule, so it is not added again.
            Some(old) if change.removed ->
              Ok(ledger.Entry(..old, digest: change.entry.digest))
            old -> {
              let kind = manifest.kind(change.entry)
              let name = change.entry.name
              use locator <- result.map(
                resources.stage(
                  transaction,
                  target.person,
                  change.entry,
                  option.map(old, fn(old) { old.locator }),
                  target.url,
                  target.commit,
                  distribution.archive,
                  now,
                )
                |> result.map_error(Resource(kind, name, _)),
              )
              ledger.Entry(kind, name, change.entry.digest, locator)
            }
          }
        }),
      )
      let next = revision(base) + 1
      let state =
        ledger.State(
          distribution.name,
          target.url,
          target.commit,
          distribution.reviewed,
          approval,
          next,
          entries,
        )
      ledger.save(transaction, target.person, state)
      |> result.map_error(NotStored)
      |> result.replace(applied("Installed", distribution.name, next))
    }
  }
}

fn installed(target: Target, base: Base) -> Bool {
  case base.state {
    Some(state) -> state.commit == target.commit
    None -> False
  }
}

fn revision(base: Base) -> Int {
  case base.state {
    Some(state) -> state.revision
    None -> 0
  }
}

fn approval_for(
  target: Target,
  distribution: Distribution,
  base: Base,
) -> String {
  let previous = case base.state {
    None -> []
    Some(state) -> [
      state.commit,
      state.reviewed,
      ..list.flat_map(state.entries, fn(one) {
        [one.kind, one.name, one.digest, one.locator]
      })
    ]
  }
  identity.hash([
    "kumonren-agent-distribution-v1",
    target.person,
    target.url,
    target.commit,
    distribution.name,
    distribution.reviewed,
    int.to_string(base.erased_at),
    int.to_string(revision(base)),
    ..previous
  ])
}

fn applied(verb: String, name: String, revision: Int) -> String {
  verb
  <> " "
  <> name
  <> " at personal distribution revision "
  <> int.to_string(revision)
  <> "."
}

fn preview(
  target: Target,
  distribution: Distribution,
  base: Base,
  changes: List(Change),
) -> String {
  let next =
    revision(base)
    + case installed(target, base) {
      True -> 0
      False -> 1
    }
  review.report(
    distribution.name,
    target.person,
    target.url,
    target.commit,
    distribution.reviewed,
    revision(base),
    next,
    changes,
    approval_for(target, distribution, base),
  )
}
