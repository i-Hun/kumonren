//// The file in which `rights-now` keeps what was taken away, so that `restored`
//// can take it away again from an older database.

import agent_fence.{Decision}
import agent_keys.{Withheld}
import erasure.{type Tombstone}
import gleam/bit_array
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/string
import hub/restore_policy
import hub/restore_protections
import pog
import rights
import storage
import wiki

const header = "kumonren-rights\t1"

/// What a rights file holds.
pub type Newer {
  Newer(
    /// Scope, person and role.
    roles: List(#(String, String, String)),
    /// Scope, skill and the scope that may use it.
    shares: List(#(String, String, String)),
    disabled: List(String),
    erased: List(Tombstone),
    /// Scope and name of agents.
    quarantined: List(#(String, String)),
    /// Wiki page and the source that a person took out of it.
    withdrawn: List(#(String, String)),
    /// Key and the scope and name of the agent it was taken from.
    withheld: List(#(String, String, String)),
    /// Absent in older rights files; not an empty current snapshot.
    protections: Option(restore_protections.Marks),
    /// Absent in older rights files, as `protections`.
    policy: Option(restore_policy.Marks),
  )
}

/// Why a file is no rights file, or not a whole one.
pub type FileProblem {
  OtherHeader
  NoEndLine
  OtherLineCount
  UnknownLine(line: String)
  RoleNamedTwice
}

pub fn problem_to_string(problem: FileProblem) -> String {
  case problem {
    OtherHeader -> "it does not begin with the header"
    NoEndLine -> "it has no end line"
    OtherLineCount -> "its end line does not count the lines before it"
    UnknownLine(line:) ->
      "a line that is not understood: " <> string.inspect(line)
    RoleNamedTwice -> "a role is named twice"
  }
}

/// The fields of each line, between the header and the end line.
pub fn write(lines: List(List(String))) -> String {
  let lines = list.map(lines, string.join(_, "\t"))
  let end = "end\t" <> int.to_string(list.length(lines))
  string.join([header, ..list.append(lines, [end])], "\n")
}

/// The lines of quarantined agents, of withdrawals from wiki pages and of keys
/// taken from agents. A source is any text, so it is written in Base64.
pub fn marks(
  database: pog.Connection,
) -> Result(List(List(String)), storage.Failure) {
  use agents <- result.try(agent_fence.all_quarantined(database))
  use withdrawn <- result.try(wiki.withdrawals(database))
  use withheld <- result.map(agent_keys.all(database))
  list.flatten([
    list.map(agents, fn(agent) { ["quarantined", agent.0, agent.1] }),
    list.map(withdrawn, fn(one) {
      let source = <<one.1:utf8>> |> bit_array.base64_url_encode(False)
      ["withdrawn", one.0, source]
    }),
    list.map(withheld, fn(one) { ["withheld", one.key, one.scope, one.name] }),
  ])
}

/// Quarantines the agents, withdraws the sources and takes the keys away that
/// the database does not know of. How many of each. Turns and triggers are ended
/// by the restore.
pub fn redo(
  transaction: pog.Connection,
  newer: Newer,
  actor: String,
) -> Result(#(Int, Int, Int), storage.Failure) {
  use keys <- result.try(
    list.try_fold(newer.withheld, 0, fn(count, one) {
      let #(key, scope, name) = one
      let withheld = Withheld(key, scope, name)
      use new <- result.map(agent_keys.withhold(transaction, withheld))
      case new {
        True -> count + 1
        False -> count
      }
    }),
  )
  use agents <- result.try(
    list.try_fold(newer.quarantined, 0, fn(count, agent) {
      let #(scope, name) = agent
      use Nil <- result.try(agent_fence.lock(transaction, scope, name))
      use current <- result.try(agent_fence.latest(transaction, scope, name))
      case current.quarantined {
        True -> Ok(count)
        False ->
          agent_fence.record(
            transaction,
            scope,
            name,
            Decision(
              current.revision + 1,
              True,
              actor,
              "quarantined after the backup that was restored",
              [],
              0,
            ),
          )
          |> result.replace(count + 1)
      }
    }),
  )
  use sources <- result.map(
    list.try_fold(newer.withdrawn, 0, fn(count, one) {
      use new <- result.map(wiki.withdraw_again(transaction, one.0, one.1))
      case new {
        True -> count + 1
        False -> count
      }
    }),
  )
  #(agents, sources, keys)
}

/// What `redo` did, for the terminal.
pub fn redone(done: #(Int, Int, Int)) -> String {
  int.to_string(done.0)
  <> " agents quarantined again, "
  <> int.to_string(done.1)
  <> " wiki withdrawals done again, "
  <> int.to_string(done.2)
  <> " keys withheld again"
}

pub fn parse(text: String) -> Result(Newer, FileProblem) {
  let lines = case list.reverse(string.split(text, "\n")) {
    ["", ..rest] -> list.reverse(rest)
    all -> list.reverse(all)
  }
  case lines {
    [first, "protections\t1", "policy\t1", ..rest] if first == header ->
      parse_body(
        rest,
        Some(restore_protections.empty()),
        Some(restore_policy.empty()),
        2,
      )
    [first, "protections\t1", ..rest] if first == header ->
      parse_body(rest, Some(restore_protections.empty()), None, 1)
    [first, ..rest] if first == header -> parse_body(rest, None, None, 0)
    _ -> Error(OtherHeader)
  }
}

fn parse_body(
  lines: List(String),
  protections: Option(restore_protections.Marks),
  policy: Option(restore_policy.Marks),
  preceding: Int,
) -> Result(Newer, FileProblem) {
  case list.reverse(lines) {
    [last, ..body] -> {
      use _ <- result.try(ending(last, list.length(body) + preceding))
      use newer <- result.try(list.try_fold(
        body,
        Newer([], [], [], [], [], [], [], protections, policy),
        entry,
      ))
      once_each(newer)
    }
    [] -> Error(NoEndLine)
  }
}

fn ending(line: String, count: Int) -> Result(Nil, FileProblem) {
  case line == "end\t" <> int.to_string(count) {
    True -> Ok(Nil)
    False -> Error(OtherLineCount)
  }
}

/// The contract of `rights`: a team has leads and members, the company
/// administrators, operators and auditors.
fn can_be_held(scope: String, word: String) -> Bool {
  let role = case word {
    "member" -> Ok(rights.Member)
    "lead" -> Ok(rights.Lead)
    "auditor" -> Ok(rights.Auditor)
    "operator" -> Ok(rights.Operator)
    _ -> Error(Nil)
  }
  case role {
    Ok(role) -> rights.can_be_given(rights.Grant(scope:, role:))
    Error(Nil) -> False
  }
}

fn entry(newer: Newer, line: String) -> Result(Newer, FileProblem) {
  let fields = string.split(line, "\t")
  case list.contains(fields, ""), fields {
    False, ["role", scope, person, role] ->
      case can_be_held(scope, role) {
        True ->
          Ok(Newer(..newer, roles: [#(scope, person, role), ..newer.roles]))
        False -> Error(UnknownLine(line))
      }
    False, ["share", scope, name, with] ->
      Ok(Newer(..newer, shares: [#(scope, name, with), ..newer.shares]))
    False, ["disabled", person] ->
      Ok(Newer(..newer, disabled: [person, ..newer.disabled]))
    False, ["quarantined", scope, name] ->
      Ok(Newer(..newer, quarantined: [#(scope, name), ..newer.quarantined]))
    False, ["withdrawn", page, source] ->
      case
        bit_array.base64_url_decode(source)
        |> result.try(bit_array.to_string)
      {
        Ok(source) ->
          Ok(Newer(..newer, withdrawn: [#(page, source), ..newer.withdrawn]))
        Error(Nil) -> Error(UnknownLine(line))
      }
    False, ["withheld", key, scope, name] ->
      Ok(Newer(..newer, withheld: [#(key, scope, name), ..newer.withheld]))
    False, ["erased", kind, id, at] ->
      case erasure.subject(kind, id), int.parse(at) {
        Ok(subject), Ok(at) -> {
          let one = erasure.Tombstone(subject, at)
          Ok(Newer(..newer, erased: [one, ..newer.erased]))
        }
        _, _ -> Error(UnknownLine(line))
      }
    False, ["hosts", ..]
    | False, ["cap", ..]
    | False, ["rule", ..]
    | False, ["provider", ..]
    | False, ["forgotten", ..]
    ->
      case newer.policy {
        Some(marks) ->
          restore_policy.read(marks, fields)
          |> result.map(fn(marks) { Newer(..newer, policy: Some(marks)) })
          |> result.replace_error(UnknownLine(line))
        None -> Error(UnknownLine(line))
      }
    False, _ ->
      case newer.protections {
        Some(marks) ->
          restore_protections.read(marks, fields)
          |> result.map(fn(marks) { Newer(..newer, protections: Some(marks)) })
          |> result.replace_error(UnknownLine(line))
        None -> Error(UnknownLine(line))
      }
    True, _ -> Error(UnknownLine(line))
  }
}

/// Two roles of one person in one scope do not say which one holds.
fn once_each(newer: Newer) -> Result(Newer, FileProblem) {
  let held = list.map(newer.roles, fn(role) { #(role.0, role.1) })
  case set.size(set.from_list(held)) == list.length(held) {
    True -> Ok(newer)
    False -> Error(RoleNamedTwice)
  }
}
