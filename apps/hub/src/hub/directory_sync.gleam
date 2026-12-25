//// Makes the installation say what the company directory says (ADR-0091): who
//// may work here, and the roles that their groups give. Each step looks at what
//// the directory says now, so a repeat or a late call changes nothing that a
//// later one said.

import api_keys
import audit
import directory
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Company} as hub_company
import hub/key_revocation
import hub/scim_setting.{type Scim}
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
  tx: pog.Connection,
  scim: Scim,
  user: directory.User,
) -> Result(List(String), Stop) {
  case user.subject {
    // Nobody has signed in yet whom the directory could mean.
    None -> Ok([])
    Some(subject) -> {
      use person <- result.try(expect(tx, scim, subject, user.name))
      case user.active {
        False ->
          shut_out(tx, user, person) |> result.replace([person.person_id])
        True -> let_in(tx, scim, user, person) |> result.replace([])
      }
    }
  }
}

/// The directory means somebody else now: the roles that it gave go.
pub fn release(
  tx: pog.Connection,
  scim: Scim,
  subject: String,
) -> Result(Nil, Stop) {
  use person <- result.try(expect(tx, scim, subject, subject))
  rights.follow_directory_in(tx, person.person_id, rights.Wants([]))
  |> result.map_error(Rights)
}

/// The provider of the company. With a claim of its own for the directory, each
/// word of the provider about a person tells the copy who they are.
pub fn provider(
  db: pog.Connection,
  company: Option(Company),
  scim: Option(Scim),
) -> Option(people.Provider) {
  case company, scim {
    Some(company), Some(scim) if scim.claim != "sub" ->
      Some(
        people.observed_provider(
          company.settings,
          claim: scim.claim,
          seen: fn(lookup, subject) { seen(db, scim, lookup, subject) },
        ),
      )
    _, _ -> hub_company.provider(company)
  }
}

/// The provider vouches for `subject`, whom the directory knows by `lookup`.
pub fn seen(
  db: pog.Connection,
  scim: Scim,
  lookup: String,
  subject: String,
) -> Result(Nil, people.Unrecorded) {
  let done = {
    use tx <- storage.transaction(db, on_failure: Database)
    let copy = directory.postgres(tx)
    use Nil <- result.try(directory.lock(copy) |> result.map_error(Copy))
    use learnt <- result.try(
      directory.learn_subject(copy, lookup:, subject:)
      |> result.map_error(Copy),
    )
    case learnt {
      Some(user) -> follow(tx, scim, user)
      None -> Ok([])
    }
  }
  case done {
    Ok(shut) -> Ok(list.each(shut, forget_keys(db, _)))
    Error(stop) -> {
      wisp.log_error("directory: " <> string.inspect(stop))
      Error(people.Unrecorded)
    }
  }
}

/// Once more after the commit, as when an administrator shuts somebody out.
pub fn forget_keys(db: pog.Connection, person_id: String) -> Nil {
  case mcp_hub.person_keys.forget(db, person_id) {
    Ok(_) -> Nil
    Error(failure) ->
      wisp.log_error("keys not forgotten: " <> string.inspect(failure))
  }
}

fn expect(
  tx: pog.Connection,
  scim: Scim,
  subject: String,
  name: String,
) -> Result(people.Expected, Stop) {
  people.expect(tx, issuer: scim.issuer, subject:, name:)
  |> result.map_error(People)
}

/// Sessions, the grant for work without a browser, keys and roles go together,
/// as when an administrator shuts somebody out. The last administrator keeps the
/// role, without access.
fn shut_out(
  tx: pog.Connection,
  user: directory.User,
  person: people.Expected,
) -> Result(Nil, Stop) {
  let id = person.person_id
  use Nil <- result.try(case person.admission {
    people.ShutOut -> Ok(Nil)
    people.Waits | people.LetIn -> {
      use Nil <- result.try(
        people.disable(
          people.in_transaction(tx),
          person_id: id,
          by: audit.Installation,
        )
        |> result.map_error(People),
      )
      directory.set_shut(directory.postgres(tx), user.id, True)
      |> result.map_error(Copy)
    }
  })
  use _ <- result.try(
    mcp_hub.person_keys.forget(tx, id) |> result.map_error(Database),
  )
  use Nil <- result.try(
    key_revocation.revoke_of(tx, id, by: audit.Installation)
    |> result.map_error(fn(failed) {
      case failed {
        key_revocation.Keys(trouble) -> Keys(trouble)
        key_revocation.NotStored(failure) -> Database(failure)
      }
    }),
  )
  rights.follow_directory_in(tx, id, rights.Gone) |> result.map_error(Rights)
}

/// The directory lets in again only whom it shut out itself: what an
/// administrator decided stands.
fn let_in(
  tx: pog.Connection,
  scim: Scim,
  user: directory.User,
  person: people.Expected,
) -> Result(Nil, Stop) {
  let id = person.person_id
  let enable = fn() {
    people.enable(
      people.in_transaction(tx),
      person_id: id,
      by: audit.Installation,
    )
    |> result.map_error(People)
  }
  use may <- result.try(case user.shut, person.admission {
    True, people.Waits | True, people.LetIn | True, people.ShutOut -> {
      use Nil <- result.try(enable())
      directory.set_shut(directory.postgres(tx), user.id, False)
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
      use names <- result.try(
        directory.group_names(directory.postgres(tx), user.id)
        |> result.map_error(Copy),
      )
      let names = list.map(names, string.lowercase)
      let grants =
        list.filter_map(scim.groups, fn(group) {
          case list.contains(names, group.0) {
            True -> Ok(group.1)
            False -> Error(Nil)
          }
        })
      rights.follow_directory_in(tx, id, rights.Wants(grants))
      |> result.map_error(Rights)
    }
  }
}
