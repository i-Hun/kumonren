//// Public entry for the approval rules of tools: who may allow a call
//// of a tool, and the open questions that one person may answer. `approvals` is
//// the entry for one question.

import approvals/rules/postgres
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pog
import storage

/// The people who may allow a call of `tool`: `server/tool`, every tool of a
/// server as `server/*`, or `send`.
pub type Rule {
  Rule(tool: String, approvers: List(String))
}

/// Why a rule was not written.
pub type Refusal {
  /// The field is named.
  Invalid(field: String)
  Failed(storage.Failure)
}

/// One open question with what its approver has to see.
pub type Waiting {
  Waiting(
    request_id: String,
    turn_id: String,
    tool: String,
    arguments: String,
    action_digest: String,
    /// RFC 3339 in UTC.
    expires_at: String,
  )
}

/// The most approvers of one rule.
pub const approvers_limit = 50

/// The approver that is not a person: a model that may answer yes before the
/// named people are needed.
pub const automatic = "automatic:review"

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:"

/// Hold the rules stable through an automatic decision or its use.
pub fn hold(transaction: pog.Connection) -> Result(Nil, storage.Failure) {
  postgres.hold(transaction)
}

/// The locked question was answered by the automatic approver.
pub fn automatically_answered(
  transaction: pog.Connection,
  request_id: String,
) -> Result(Bool, storage.Failure) {
  postgres.automatically_answered(transaction, request_id, automatic)
}

/// Every rule, by tool.
pub fn list(database: pog.Connection) -> Result(List(Rule), storage.Failure) {
  use found <- result.map(postgres.list(database))
  list.map(found, fn(row) { Rule(tool: row.0, approvers: row.1) })
}

/// Writes the rule of a tool, over the one that was there.
pub fn put(
  database: pog.Connection,
  tool tool: String,
  approvers approvers: List(String),
  person person: String,
) -> Result(Nil, Refusal) {
  use rule <- result.try(checked(Rule(tool:, approvers:)))
  postgres.put(database, rule.tool, rule.approvers, person)
  |> result.map_error(Failed)
}

/// The rule as `put` writes it, or why it does not.
pub fn checked(rule: Rule) -> Result(Rule, Refusal) {
  let approvers = rule.approvers |> list.unique |> list.sort(string.compare)
  let count = list.length(approvers)
  use <- bool.guard(!is_tool(rule.tool), Error(Invalid("tool")))
  use <- bool.guard(
    count == 0
      || count > approvers_limit
      || !list.all(approvers, is_id)
      // What it does not allow needs a person to answer it.
      || approvers == [automatic],
    Error(Invalid("approvers")),
  )
  Ok(Rule(..rule, approvers:))
}

/// Whether a rule may name this: `server/tool`, `server/*`, `send` or a tool of
/// the browser.
pub fn is_tool(tool: String) -> Bool {
  case string.split(tool, "/") {
    ["send"]
    | ["browser_open"]
    | ["browser_read"]
    | ["browser_click"]
    | ["browser_type"]
    | ["browser_screenshot"]
    | ["browser_sign_in"] -> True
    [server, "*"] -> is_id(server)
    [server, name] -> is_id(server) && is_id(name)
    _ -> False
  }
}

/// Whether there was a rule to remove.
pub fn remove(
  database: pog.Connection,
  tool: String,
) -> Result(Bool, storage.Failure) {
  postgres.delete(database, tool) |> result.map(fn(count) { count > 0 })
}

/// Who may allow a call of this tool, or nothing without a rule. The rule of the
/// tool itself counts before the one of its server.
pub fn approvers(rules: List(Rule), tool: String) -> Option(List(String)) {
  let named = fn(name) {
    list.find(rules, fn(rule) { rule.tool == name })
    |> result.map(fn(rule) { rule.approvers })
  }
  let found = case named(tool), string.split_once(tool, "/") {
    Ok(approvers), _ -> Ok(approvers)
    Error(Nil), Ok(#(server, _)) -> named(server <> "/*")
    Error(Nil), Error(Nil) -> Error(Nil)
  }
  case found {
    Ok(approvers) -> Some(approvers)
    Error(Nil) -> None
  }
}

pub const waiting_limit = 200

pub opaque type WaitingCursor {
  WaitingCursor(created_at: String, request_id: String)
}

pub type WaitingPage {
  WaitingPage(questions: List(Waiting), next: Option(WaitingCursor))
}

/// The first page of open questions that name this person, oldest first.
pub fn waiting_for(
  database: pog.Connection,
  person: String,
) -> Result(List(Waiting), storage.Failure) {
  use page <- result.map(waiting_page(database, person, None))
  page.questions
}

/// A bounded page of recorded recipients, before the hub checks current access.
pub fn waiting_page(
  database: pog.Connection,
  person: String,
  after: Option(WaitingCursor),
) -> Result(WaitingPage, storage.Failure) {
  let WaitingCursor(created_at, request_id) =
    option.unwrap(after, WaitingCursor("", ""))
  use found <- result.map(postgres.waiting_for(
    database,
    person,
    created_at,
    request_id,
    waiting_limit,
  ))
  let next = case found.count == waiting_limit {
    True ->
      list.last(found.rows)
      |> option.from_result
      |> option.map(fn(row) { WaitingCursor(row.cursor_time, row.request_id) })
    False -> None
  }
  let questions =
    list.map(found.rows, fn(row) {
      Waiting(
        request_id: row.request_id,
        turn_id: row.turn_id,
        tool: row.tool,
        arguments: row.arguments,
        action_digest: row.action_digest,
        expires_at: row.expires_at,
      )
    })
  WaitingPage(questions, next)
}

/// One open question and who may answer it.
pub type Asked {
  Asked(
    request_id: String,
    turn_id: String,
    tool: String,
    arguments: String,
    approvers: List(String),
    /// RFC 3339 in UTC.
    expires_at: String,
  )
}

/// The open questions of everybody, the newest first.
pub fn all_waiting(
  database: pog.Connection,
) -> Result(List(Asked), storage.Failure) {
  use found <- result.map(postgres.all_waiting(database))
  list.map(found, fn(row) {
    Asked(
      request_id: row.request_id,
      turn_id: row.turn_id,
      tool: row.tool,
      arguments: row.arguments,
      approvers: row.approvers,
      expires_at: row.expires_at,
    )
  })
}

/// Who may answer the question with this id. Empty when there is none.
pub fn asked_of(
  database: pog.Connection,
  request_id: String,
) -> Result(List(String), storage.Failure) {
  postgres.asked(database, request_id)
}

/// Withdraws automatic eligibility from an unused question, keeping its
/// named people and deadline. False means there is nobody to answer it.
pub fn require_human(
  database: pog.Connection,
  request_id: String,
) -> Result(Bool, storage.Failure) {
  postgres.require_human(database, request_id, automatic)
}

/// 1..128 characters that the audit journal takes, without `/`.
fn is_id(value: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= 128
  && list.all(characters, string.contains(id_characters, _))
}
