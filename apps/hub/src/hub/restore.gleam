//// What the operator does so that a restored database is safe to run. A backup
//// is older than the world: it holds rights that were taken away since,
//// signed-in browsers, revoked keys of programs, unused approvals, MCP servers
//// that were switched off since and turns that may have sent something
//// already. The index of the search engine for memory records is not in it.
//// `rights-now` writes down the newest rights of a running installation, and
//// `restored` runs before any hub or engine starts.

import api_keys
import approvals
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string
import hub/mattermost/inbox
import mattermost
import mcp_hub
import memory
import people
import pog
import rights
import sessions
import simplifile
import skill_hub
import storage
import webhooks

/// Who is written in the records.
const installation = "installation"

const header = "kumoren-rights\t1"

/// The rights as a rights file holds them.
type Newer {
  Newer(
    /// Scope, person and role.
    roles: List(#(String, String, String)),
    /// Scope, skill and the scope that may use it.
    shares: List(#(String, String, String)),
    disabled: List(String),
  )
}

/// The current rights as tab separated lines.
pub fn rights_now(db: pog.Connection) -> Result(String, String) {
  use roles <- result.try(told(rights.current_roles(db)))
  use shares <- result.try(told(skill_hub.postgres(db).current_shares()))
  use everybody <- result.map(told(people.everybody(people.postgres(db))))
  let lines =
    list.flatten([
      list.map(roles, fn(held) { ["role", held.0, held.1, held.2] }),
      list.map(shares, fn(share) { ["share", share.0, share.1, share.2] }),
      list.filter_map(everybody, fn(listed) {
        case listed.status == people.Disabled {
          True -> Ok(["disabled", listed.person.id])
          False -> Error(Nil)
        }
      }),
    ])
    |> list.map(string.join(_, "\t"))
  let end = "end\t" <> int.to_string(list.length(lines))
  string.join([header, ..list.append(lines, [end])], "\n")
}

/// Every step may be run again. After an `Error` the steps before it are done,
/// and the command is run once more. A rights file that does not pass changes
/// nothing.
pub fn restored(
  db: pog.Connection,
  rights_file: Option(String),
) -> Result(String, String) {
  use newer <- result.try(case rights_file {
    None -> Ok(None)
    Some(path) -> read(path) |> result.map(Some)
  })
  use withdrawn <- result.try(case newer {
    None -> Ok("rights: not compared, what was taken away since stays")
    Some(newer) -> withdraw(db, newer)
  })
  use signed_out <- result.try(told(people.sign_everyone_out(db)))
  // Nobody knows which of them their owners revoked since the backup.
  use program_keys <- result.try(told(api_keys.revoke_every(db)))
  use addresses <- result.try(told(webhooks.turn_off_every(db)))
  use cancelled <- result.try(told(approvals.cancel_all(db)))
  use ended <- result.try(told(sessions.postgres_turns(db).end_unfinished()))
  use finished <- result.try(told(sessions.sandbox_operations.finish_all(db)))
  use bot <- result.try(
    told(mattermost.restored(db, overlap_ms: inbox.overlap_ms)),
  )
  use servers <- result.try(told(mcp_hub.catalog(db).switch_all_off()))
  use keys <- result.try(told(mcp_hub.person_keys.forget_all(db)))
  use _ <- result.map(told(memory.forget_index(db)))
  [
    withdrawn,
    "sign-in: "
      <> int.to_string(signed_out.sessions)
      <> " browser sessions ended, "
      <> int.to_string(signed_out.people)
      <> " people have to sign in again",
    "api keys: " <> int.to_string(program_keys) <> " revoked",
    "notifications: " <> int.to_string(addresses) <> " addresses switched off",
    "approvals: " <> int.to_string(cancelled) <> " cancelled",
    "turns: " <> int.to_string(ended) <> " ended",
    "sandbox operations: " <> int.to_string(finished) <> " finished",
    "mattermost: "
      <> int.to_string(bot.codes)
      <> " link codes deleted, "
      <> int.to_string(bot.links)
      <> " accounts unlinked, "
      <> int.to_string(bot.posts)
      <> " posts closed",
    "mcp servers: "
      <> int.to_string(servers)
      <> " switched off, "
      <> int.to_string(keys)
      <> " keys of people deleted",
    "memory index: to be built again",
  ]
  |> string.join("\n")
}

fn told(outcome: Result(value, refusal)) -> Result(value, String) {
  result.map_error(outcome, string.inspect)
}

/// What the file does not have is taken away, in one transaction.
fn withdraw(db: pog.Connection, newer: Newer) -> Result(String, String) {
  use tx <- storage.transaction(db, on_failure: string.inspect)
  use roles <- result.try(
    told(rights.limit_roles_in(tx, newer.roles, installation)),
  )
  use shares <- result.try(
    told(skill_hub.postgres(tx).limit_shares(newer.shares, installation)),
  )
  use disabled <- result.map(disable(tx, newer.disabled))
  "rights: "
  <> int.to_string(roles)
  <> " roles withdrawn or lowered, "
  <> int.to_string(shares)
  <> " shares taken back, "
  <> int.to_string(disabled)
  <> " people disabled"
}

/// The number of people who were not disabled before. Unknown people and the
/// local user, who cannot be disabled, are passed over.
fn disable(tx: pog.Connection, ids: List(String)) -> Result(Int, String) {
  let store = people.in_transaction(tx)
  use everybody <- result.try(told(people.everybody(store)))
  let listed = set.from_list(ids)
  let found =
    list.filter(everybody, fn(one) {
      set.contains(listed, one.person.id)
      && one.person.id != people.local_user.id
    })
  use _ <- result.map(
    list.try_each(found, fn(one) {
      let person = one.person.id
      use _ <- result.try(case one.status == people.Disabled {
        True -> Ok(Nil)
        False -> told(people.disable(store, person_id: person))
      })
      rights.remove_person(
        rights.in_transaction(tx),
        member: person,
        by: installation,
      )
      |> told
    }),
  )
  list.count(found, fn(one) { one.status != people.Disabled })
}

fn read(path: String) -> Result(Newer, String) {
  use text <- result.try(
    simplifile.read(path)
    |> result.map_error(fn(error) {
      path <> ": " <> simplifile.describe_error(error)
    }),
  )
  parse(text)
  |> result.map_error(fn(reason) {
    path <> " is not a rights file, nothing was changed: " <> reason
  })
}

fn parse(text: String) -> Result(Newer, String) {
  let lines = case list.reverse(string.split(text, "\n")) {
    ["", ..rest] -> list.reverse(rest)
    all -> list.reverse(all)
  }
  case lines {
    [first, ..rest] if first == header ->
      case list.reverse(rest) {
        [last, ..body] -> {
          use _ <- result.try(ending(last, list.length(body)))
          use newer <- result.try(list.try_fold(body, Newer([], [], []), entry))
          once_each(newer)
        }
        [] -> Error("it has no end line")
      }
    _ -> Error("it does not begin with the header")
  }
}

fn ending(line: String, count: Int) -> Result(Nil, String) {
  case line == "end\t" <> int.to_string(count) {
    True -> Ok(Nil)
    False -> Error("its end line does not count the lines before it")
  }
}

fn entry(newer: Newer, line: String) -> Result(Newer, String) {
  let fields = string.split(line, "\t")
  let refused = Error("a line that is not understood: " <> string.inspect(line))
  case list.contains(fields, ""), fields {
    False, ["role", scope, person, "member" as role]
    | False, ["role", scope, person, "lead" as role]
    -> Ok(Newer(..newer, roles: [#(scope, person, role), ..newer.roles]))
    False, ["share", scope, name, with] ->
      Ok(Newer(..newer, shares: [#(scope, name, with), ..newer.shares]))
    False, ["disabled", person] ->
      Ok(Newer(..newer, disabled: [person, ..newer.disabled]))
    _, _ -> refused
  }
}

/// Two roles of one person in one scope do not say which one holds.
fn once_each(newer: Newer) -> Result(Newer, String) {
  let held = list.map(newer.roles, fn(role) { #(role.0, role.1) })
  case set.size(set.from_list(held)) == list.length(held) {
    True -> Ok(newer)
    False -> Error("a role is named twice")
  }
}
