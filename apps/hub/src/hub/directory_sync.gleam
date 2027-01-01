//// Makes the installation say what the company directory says: who
//// may work here, and the roles that their groups give. Each step looks at what
//// the directory says now, so a repeat or a late call changes nothing that a
//// later one said. `hub/directory_word` takes in what the sign-in provider says,
//// `hub/directory_settle` brings everybody up to date after a large change.

import api_keys
import audit
import browser
import directory
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Scim}
import hub/key_revocation
import mcp_hub
import people
import pog
import rights
import storage
import wisp

/// Why nothing was changed.
pub type Stop {
  Copy(directory.Refusal)
  People(people.Refusal)
  Rights(rights.Refusal)
  Keys(api_keys.Trouble)
  Database(storage.Failure)
  /// Somebody has not what the directory says after many rounds: others change it
  /// too.
  StillBehind
}

/// What the directory does to the access of a person.
type Step {
  Stays
  ShutsOut
  SetsAside
  LetsIn
}

/// What is due to a person whom the directory means.
type Due {
  Due(
    user: directory.User,
    person_id: String,
    step: Step,
    /// `None`: their roles are not the business of the directory.
    roles: Option(rights.Directory),
  )
}

/// The one place that says what the copy and the settings mean for a person who
/// is in these groups.
///
/// Who is only in none of the groups that may work here waits, and nothing of
/// theirs is removed, so that joining a group gives all of it back: the order in
/// which a provider sends a person and their groups is not told. The directory
/// lets in again only whom it shut out itself: what an administrator decided
/// stands.
fn decide(
  scim: Scim,
  user: directory.User,
  groups: List(String),
  person: people.Expected,
) -> Due {
  let roles =
    list.filter_map(scim.groups, fn(group) {
      case list.contains(groups, group.0) {
        True -> Ok(group.1)
        False -> Error(Nil)
      }
    })
    |> rights.Wants
    |> Some
  let named =
    scim.allowed == [] || list.any(groups, list.contains(scim.allowed, _))
  let due = fn(step, roles) { Due(user, person.person_id, step, roles) }
  case user.active, named, person.admission {
    False, _, people.ShutOut -> due(Stays, Some(rights.Gone))
    False, _, people.Waits | False, _, people.LetIn ->
      due(ShutsOut, Some(rights.Gone))
    True, False, people.ShutOut -> due(Stays, None)
    True, False, people.Waits -> due(Stays, roles)
    True, False, people.LetIn -> due(SetsAside, roles)
    True, True, _ if user.shut -> due(LetsIn, roles)
    True, True, people.Waits -> due(LetsIn, roles)
    True, True, people.LetIn -> due(Stays, roles)
    True, True, people.ShutOut -> due(Stays, None)
  }
}

/// Those of them for whom `follow` has something to do. Who loses something comes
/// first. It reads without a lock, so it delays nobody.
pub fn behind(
  database: pog.Connection,
  scim: Scim,
  users: List(directory.User),
) -> Result(List(directory.User), Stop) {
  use groups <- result.try(group_names(database, users))
  let subjects = list.map(users, fn(user) { user.subject }) |> option.values
  use found <- result.try(
    people.find_expected(database, issuer: scim.issuer, subjects:)
    |> result.map_error(People),
  )
  let found = dict.from_list(found)
  let due = {
    // Without a subject nobody has signed in yet whom the directory could mean.
    use user <- list.filter_map(users)
    use subject <- result.map(option.to_result(user.subject, Nil))
    case dict.get(found, subject) {
      Ok(person) -> decide(scim, user, groups(user), person)
      // `follow` writes those who were never here.
      Error(Nil) -> Due(user, "", LetsIn, None)
    }
  }
  let with = fn(step) { list.filter(due, fn(due) { due.step == step }) }
  let staying = with(Stays)
  use changing <- result.map(
    rights.follow_directory_in(database, roles(staying), write: False)
    |> result.map_error(Rights),
  )
  let staying =
    list.map(staying, fn(due) { #(due.person_id, due) }) |> dict.from_list
  let changing = list.filter_map(changing, dict.get(staying, _))
  [with(ShutsOut), with(SetsAside), changing, with(LetsIn)]
  |> list.flatten
  |> list.map(fn(due) { due.user })
}

fn roles(due: List(Due)) -> List(#(String, rights.Directory)) {
  use Due(person_id:, roles:, ..) <- list.filter_map(due)
  option.to_result(roles, Nil)
  |> result.map(fn(roles) { #(person_id, roles) })
}

/// In the transaction of the change to the copy, whose lock the caller holds.
/// It locks people first and the roles of the company last, as whoever shuts
/// somebody out. `released` is a subject whom the directory meant until now: the
/// roles that it gave them go. The answer is who was shut out, so that the caller
/// can end once more, after the commit, what a sign-in under way may have kept.
pub fn follow(
  transaction: pog.Connection,
  scim: Scim,
  users: List(directory.User),
  released released: Option(String),
) -> Result(List(String), Stop) {
  use groups <- result.try(group_names(transaction, users))
  use before <- result.try(case released {
    None -> Ok([])
    Some(subject) -> {
      use person <- result.map(expect(transaction, scim, subject, subject))
      [#(person.person_id, rights.Wants([]))]
    }
  })
  use followed <- result.try({
    use user <- list.try_map(users)
    case user.subject {
      None -> Ok([])
      Some(subject) -> {
        use person <- result.try(expect(transaction, scim, subject, user.name))
        let due = decide(scim, user, groups(user), person)
        apply(transaction, due) |> result.replace([due])
      }
    }
  })
  let followed = list.flatten(followed)
  use _ <- result.map(
    list.append(before, roles(followed))
    |> rights.follow_directory_in(transaction, _, write: True)
    |> result.map_error(Rights),
  )
  list.filter(followed, fn(due) { !due.user.active })
  |> list.map(fn(due) { due.person_id })
}

fn apply(transaction: pog.Connection, due: Due) -> Result(Nil, Stop) {
  let Due(user:, person_id:, step:, ..) = due
  let everybody = people.in_transaction(transaction)
  let by = audit.Installation
  let set_shut = fn(shut) {
    directory.set_shut(directory.postgres(transaction), user.id, shut)
    |> result.map_error(Copy)
  }
  use Nil <- result.try(case step {
    Stays -> Ok(Nil)
    SetsAside ->
      people.set_aside(everybody, person_id:, by:) |> result.map_error(People)
    LetsIn -> {
      use Nil <- result.try(
        people.enable(everybody, person_id:, by:) |> result.map_error(People),
      )
      case user.shut {
        True -> set_shut(False)
        False -> Ok(Nil)
      }
    }
    ShutsOut -> {
      use Nil <- result.try(
        people.disable(everybody, person_id:, by:) |> result.map_error(People),
      )
      set_shut(True)
    }
  })
  // Also for one who is shut out already: a repeat ends what was left.
  case user.active {
    True -> Ok(Nil)
    False -> end_access(transaction, person_id)
  }
}

/// Sessions, the grant for work without a browser, keys and roles go together,
/// as when an administrator shuts somebody out. The last administrator keeps the
/// role, without access.
fn end_access(
  transaction: pog.Connection,
  person_id: String,
) -> Result(Nil, Stop) {
  use _ <- result.try(
    mcp_hub.forget_person_keys(transaction, person_id)
    |> result.map_error(Database),
  )
  use Nil <- result.try(
    browser.forget(transaction, person_id) |> result.map_error(Database),
  )
  key_revocation.revoke_of(transaction, person_id, by: audit.Installation)
  |> result.map_error(fn(failed) {
    case failed {
      key_revocation.Keys(trouble) -> Keys(trouble)
      key_revocation.NotStored(failure) -> Database(failure)
    }
  })
}

/// The groups of each of them, in lower case, as the settings hold them.
fn group_names(
  database: pog.Connection,
  users: List(directory.User),
) -> Result(fn(directory.User) -> List(String), Stop) {
  use names <- result.map(
    directory.postgres(database)
    |> directory.group_names(list.map(users, fn(user) { user.id }))
    |> result.map_error(Copy),
  )
  let names = list.group(names, fn(one) { one.0 })
  fn(user: directory.User) {
    dict.get(names, user.id)
    |> result.unwrap([])
    |> list.map(fn(one) { string.lowercase(string.trim(one.1)) })
  }
}

/// Once more after the commit, as when an administrator shuts somebody out.
pub fn forget_keys(database: pog.Connection, person_id: String) -> Nil {
  let forgotten =
    mcp_hub.forget_person_keys(database, person_id)
    |> result.try(fn(_) { browser.forget(database, person_id) })
  case forgotten {
    Ok(_) -> Nil
    Error(failure) ->
      wisp.log_error("keys not forgotten: " <> string.inspect(failure))
  }
}

/// Whether the same work may succeed in a moment.
pub fn is_temporary(stop: Stop) -> Bool {
  case stop {
    Copy(refusal) -> refusal == directory.TryAgain
    Rights(refusal) -> refusal == rights.TryAgain
    Database(failure) -> failure == storage.Unavailable
    Keys(trouble) -> trouble == api_keys.TryAgain
    People(people.TryAgain(_)) | StillBehind -> True
    People(people.NotSignedIn)
    | People(people.AttemptRefused)
    | People(people.ProviderRefused(_))
    | People(people.PersonDisabled)
    | People(people.AwaitingApproval)
    | People(people.UnknownPerson)
    | People(people.LocalUser)
    | People(people.Failed(_)) -> False
  }
}

fn expect(
  transaction: pog.Connection,
  scim: Scim,
  subject: String,
  name: String,
) -> Result(people.Expected, Stop) {
  people.expect(transaction, issuer: scim.issuer, subject:, name:)
  |> result.map_error(People)
}
