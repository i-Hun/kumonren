//// Makes the installation say what the company directory says: who
//// may work here, and the roles that their groups give. Each step looks at what
//// the directory says now, so a repeat or a late call changes nothing that a
//// later one said.

import api_keys
import audit
import browser
import directory
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Company, type Scim} as hub_company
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
}

/// In the transaction of the change to the copy, whose lock the caller holds.
/// The answer is the person who was shut out, so that the caller can end once
/// more, after the commit, what a sign-in under way may have kept.
pub fn follow(
  transaction: pog.Connection,
  scim: Scim,
  user: directory.User,
) -> Result(List(String), Stop) {
  case user.subject {
    // Nobody has signed in yet whom the directory could mean.
    None -> Ok([])
    Some(subject) -> {
      use person <- result.try(expect(transaction, scim, subject, user.name))
      use stays <- result.try(may_work(transaction, scim, user))
      case stays {
        False ->
          shut_out(transaction, user, person)
          |> result.replace([person.person_id])
        True -> let_in(transaction, scim, user, person) |> result.replace([])
      }
    }
  }
}

/// Active, and in one of the groups that the settings name, if they name any.
fn may_work(
  transaction: pog.Connection,
  scim: Scim,
  user: directory.User,
) -> Result(Bool, Stop) {
  case user.active, scim.allowed {
    False, _ -> Ok(False)
    True, [] -> Ok(True)
    True, allowed -> {
      use names <- result.map(group_names(transaction, user))
      list.any(names, list.contains(allowed, _))
    }
  }
}

/// In lower case, as the settings hold them.
fn group_names(
  transaction: pog.Connection,
  user: directory.User,
) -> Result(List(String), Stop) {
  directory.group_names(directory.postgres(transaction), user.id)
  |> result.map(list.map(_, string.lowercase))
  |> result.map_error(Copy)
}

/// The directory means somebody else now: the roles that it gave go.
pub fn release(
  transaction: pog.Connection,
  scim: Scim,
  subject: String,
) -> Result(Nil, Stop) {
  use person <- result.try(expect(transaction, scim, subject, subject))
  rights.follow_directory_in(transaction, person.person_id, rights.Wants([]))
  |> result.map_error(Rights)
}

/// The provider of the company. With a claim of its own for the directory, each
/// word of the provider about a person tells the copy who they are.
pub fn provider(
  database: pog.Connection,
  company: Option(Company),
) -> Option(people.Provider) {
  case company, hub_company.scim(company) {
    Some(company), Some(scim) if scim.claim != "sub" ->
      Some(
        people.observed_provider(
          company.settings,
          claim: scim.claim,
          seen: fn(lookup, subject) { seen(database, scim, lookup, subject) },
        ),
      )
    _, _ -> hub_company.provider(company)
  }
}

/// The provider vouches for `subject`, whom the directory knows by `lookup`.
pub fn seen(
  database: pog.Connection,
  scim: Scim,
  lookup: String,
  subject: String,
) -> Result(Nil, people.Unrecorded) {
  let done = {
    use transaction <- storage.transaction(database, on_failure: Database)
    let copy = directory.postgres(transaction)
    use Nil <- result.try(directory.lock(copy) |> result.map_error(Copy))
    use learnt <- result.try(
      directory.learn_subject(copy, lookup:, subject:)
      |> result.map_error(Copy),
    )
    case learnt {
      Some(directory.Learnt(user:, before:)) -> {
        use Nil <- result.try(case before {
          Some(before) -> release(transaction, scim, before)
          None -> Ok(Nil)
        })
        follow(transaction, scim, user)
      }
      None -> Ok([])
    }
  }
  case done {
    Ok(shut) -> Ok(list.each(shut, forget_keys(database, _)))
    Error(stop) -> {
      wisp.log_error("directory: " <> string.inspect(stop))
      Error(people.Unrecorded)
    }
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

fn expect(
  transaction: pog.Connection,
  scim: Scim,
  subject: String,
  name: String,
) -> Result(people.Expected, Stop) {
  people.expect(transaction, issuer: scim.issuer, subject:, name:)
  |> result.map_error(People)
}

/// Sessions, the grant for work without a browser, keys and roles go together,
/// as when an administrator shuts somebody out. The last administrator keeps the
/// role, without access.
fn shut_out(
  transaction: pog.Connection,
  user: directory.User,
  person: people.Expected,
) -> Result(Nil, Stop) {
  let id = person.person_id
  use Nil <- result.try(case person.admission {
    people.ShutOut -> Ok(Nil)
    people.Waits | people.LetIn -> {
      use Nil <- result.try(
        people.disable(
          people.in_transaction(transaction),
          person_id: id,
          by: audit.Installation,
        )
        |> result.map_error(People),
      )
      directory.set_shut(directory.postgres(transaction), user.id, True)
      |> result.map_error(Copy)
    }
  })
  use _ <- result.try(
    mcp_hub.forget_person_keys(transaction, id) |> result.map_error(Database),
  )
  use Nil <- result.try(
    browser.forget(transaction, id) |> result.map_error(Database),
  )
  use Nil <- result.try(
    key_revocation.revoke_of(transaction, id, by: audit.Installation)
    |> result.map_error(fn(failed) {
      case failed {
        key_revocation.Keys(trouble) -> Keys(trouble)
        key_revocation.NotStored(failure) -> Database(failure)
      }
    }),
  )
  rights.follow_directory_in(transaction, id, rights.Gone)
  |> result.map_error(Rights)
}

/// The directory lets in again only whom it shut out itself: what an
/// administrator decided stands.
fn let_in(
  transaction: pog.Connection,
  scim: Scim,
  user: directory.User,
  person: people.Expected,
) -> Result(Nil, Stop) {
  let id = person.person_id
  let enable = fn() {
    people.enable(
      people.in_transaction(transaction),
      person_id: id,
      by: audit.Installation,
    )
    |> result.map_error(People)
  }
  use may <- result.try(case user.shut, person.admission {
    True, people.Waits | True, people.LetIn | True, people.ShutOut -> {
      use Nil <- result.try(enable())
      directory.set_shut(directory.postgres(transaction), user.id, False)
      |> result.replace(True)
      |> result.map_error(Copy)
    }
    False, people.Waits -> enable() |> result.replace(True)
    False, people.LetIn -> Ok(True)
    False, people.ShutOut -> Ok(False)
  })
  case may {
    False -> Ok(Nil)
    True -> {
      use names <- result.try(group_names(transaction, user))
      let grants =
        list.filter_map(scim.groups, fn(group) {
          case list.contains(names, group.0) {
            True -> Ok(group.1)
            False -> Error(Nil)
          }
        })
      rights.follow_directory_in(transaction, id, rights.Wants(grants))
      |> result.map_error(Rights)
    }
  }
}
