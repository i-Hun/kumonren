//// After a change of the directory that concerns many people, they get what it
//// says now. This goes in steps with a transaction each, so that nobody waits for
//// all of them. Who of them is left is read from the state itself, and a job that
//// is stored with the change goes on until nobody is: after a stop half-way too.

import directory.{type Group}
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Scim}
import hub/context.{type Context, Context}
import hub/directory_sync.{type Stop, Copy, Database, StillBehind}
import hub/sign_in_ways
import jobs
import pog
import storage
import wisp

const queue = "directory_settle"

/// The queue pauses five minutes at most between them, so these last three days.
/// Nothing else would end the access of those who are left.
const attempts = 1000

const lease_seconds = 300

/// So many people wait for each other at most.
const step_size = 100

/// The last administrator keeps the role until somebody else has it, so somebody
/// may be behind after a round who was not before it.
const rounds = 5

/// What a change leaves to do after its commit.
pub type Left {
  /// These people were shut out. They are all whom the change concerned.
  Shut(people: List(String))
  /// It concerns too many people for one transaction.
  Many(users: List(String))
}

/// Whom a change concerns. Nobody else is touched: what an administrator changed
/// by hand stands until the directory says something about that person.
pub type Concerned {
  Everybody
  /// Their ids in the directory.
  These(users: List(String))
}

/// No id looks like this.
const everybody = "*"

/// In the transaction of the change: those whose place in a group that gives a
/// role or admits is another one now. That is who joined or left, and everybody
/// after a change of the name.
pub fn group_changed(
  transaction: pog.Connection,
  scim: Scim,
  before: Option(Group),
  after: Option(Group),
) -> Result(Left, Stop) {
  let counts = fn(group: Option(Group)) {
    case group {
      Some(group) -> {
        let name = string.lowercase(group.name)
        list.contains(scim.allowed, name)
        || result.is_ok(list.key_find(scim.groups, name))
      }
      None -> False
    }
  }
  let members = fn(group: Option(Group)) {
    case group {
      Some(group) -> group.members
      None -> []
    }
  }
  let name = fn(group: Option(Group)) {
    option.map(group, fn(group) { string.lowercase(group.name) })
  }
  let #(old, new) = #(members(before), members(after))
  let change = directory.difference(old, new)
  let changed = case
    counts(before) || counts(after),
    name(before) == name(after)
  {
    False, _ -> []
    True, True -> list.append(change.left, change.joined)
    True, False -> list.append(change.left, new)
  }
  case list.length(changed) > step_size {
    True ->
      promise(transaction, These(changed))
      |> result.replace(Many(changed))
      |> result.map_error(Database)
    False -> {
      use users <- result.try(
        directory.users_of(directory.postgres(transaction), ids: changed)
        |> result.map_error(Copy),
      )
      directory_sync.follow(transaction, scim, users, released: None)
      |> result.map(Shut)
    }
  }
}

pub fn after_commit(context: Context, left: Left) -> Nil {
  case left {
    Shut(people) ->
      list.each(people, directory_sync.forget_keys(context.database, _))
    Many(users) -> begin(context, These(users))
  }
}

/// In the transaction of the change. Call `begin` after the commit: the job is
/// for what is left then.
pub fn promise(
  transaction: pog.Connection,
  concerned: Concerned,
) -> Result(Nil, storage.Failure) {
  let payload = case concerned {
    Everybody -> everybody
    These(users) -> string.join(users, " ")
  }
  let key = crypto.strong_random_bytes(16) |> bit_array.base16_encode
  case jobs.enqueue(transaction, queue:, key:, payload:, attempts:) {
    Ok(_) -> Ok(Nil)
    Error(jobs.NotEnqueued(jobs.TryAgain)) -> Error(storage.Unavailable)
    Error(jobs.InvalidJob as refusal)
    | Error(jobs.KeyReused as refusal)
    | Error(jobs.NotEnqueued(jobs.Failed(_)) as refusal) ->
      Error(storage.Defect(string.inspect(refusal)))
  }
}

/// Those who lose something come first.
fn run(
  context: Context,
  concerned: Concerned,
  rounds: Int,
) -> Result(Nil, Stop) {
  let database = context.database
  use scim <- result.try(
    sign_in_ways.directory(context) |> result.map_error(Database),
  )
  case scim {
    None -> Ok(Nil)
    Some(scim) -> {
      let copy = directory.postgres(database)
      use users <- result.try(
        case concerned {
          Everybody -> directory.users(copy, directory.everything)
          These(ids) -> directory.users_of(copy, ids:)
        }
        |> result.map_error(Copy),
      )
      use behind <- result.try(directory_sync.behind(database, scim, users))
      use <- bool.guard(behind == [], Ok(Nil))
      use <- bool.guard(rounds == 0, Error(StillBehind))
      use Nil <- result.try(
        list.map(behind, fn(user) { user.id })
        |> in_steps(context, _, step_size),
      )
      run(context, concerned, rounds - 1)
    }
  }
}

/// A defect in the data of one person holds up nobody else. Without a database
/// nothing goes on.
fn in_steps(
  context: Context,
  ids: List(String),
  size: Int,
) -> Result(Nil, Stop) {
  use done, ids <- list.fold_until(list.sized_chunk(ids, size), Ok(Nil))
  case step(context, ids) {
    Ok(Nil) -> list.Continue(done)
    Error(stop) ->
      case directory_sync.is_temporary(stop), size {
        True, _ -> list.Stop(Error(stop))
        False, 1 -> list.Continue(Error(stop))
        False, _ -> {
          let alone = in_steps(context, ids, 1)
          list.Continue(result.try(done, fn(_) { alone }))
        }
      }
  }
}

fn step(context: Context, ids: List(String)) -> Result(Nil, Stop) {
  use shut <- result.map({
    use transaction <- storage.long_transaction(
      context.database,
      on_failure: Database,
    )
    let copy = directory.postgres(transaction)
    use Nil <- result.try(directory.lock(copy) |> result.map_error(Copy))
    // Somebody may have changed the settings or the groups since.
    use scim <- result.try(
      sign_in_ways.directory(Context(..context, database: transaction))
      |> result.map_error(Database),
    )
    case scim {
      None -> Ok([])
      Some(scim) -> {
        use users <- result.try(
          directory.users_of(copy, ids:) |> result.map_error(Copy),
        )
        use users <- result.try(directory_sync.behind(transaction, scim, users))
        directory_sync.follow(transaction, scim, users, released: None)
      }
    }
  })
  list.each(shut, directory_sync.forget_keys(context.database, _))
}

pub fn worker(context: Context) -> jobs.Worker {
  use claim <- jobs.worker(queue:, lease_seconds:, idle_ms: 5000)
  let concerned = case claim.payload == everybody {
    True -> Everybody
    False -> These(string.split(claim.payload, " "))
  }
  case run(context, concerned, rounds) {
    Ok(Nil) -> jobs.done
    Error(stop) -> jobs.retry(logged(stop))
  }
}

/// For a request that has made the change: it is stored, and the job does what
/// this cannot.
pub fn begin(context: Context, concerned: Concerned) -> Nil {
  case run(context, concerned, rounds) {
    Ok(Nil) -> Nil
    Error(stop) -> {
      logged(stop)
      Nil
    }
  }
}

fn logged(stop: Stop) -> String {
  let reason = string.inspect(stop)
  wisp.log_error("directory not followed to the end: " <> reason)
  reason
}
