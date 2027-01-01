//// What an administrator or a person narrowed or deleted since a backup, as a
//// rights file keeps it: the host lists, the spending limits, the rules of who
//// approves, the model providers and the deleted memory records. A restore only
//// narrows with them: it never opens a host, raises a limit, adds a provider or
//// lets somebody approve whom a rule of either database left out. Only when the
//// two rules of a tool share nobody who may stand alone does the newer count.

import approval_rules
import egress
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import gleam/string
import hub/erase
import memory_erasure
import model_providers
import pog
import sandbox
import storage
import usage

pub type Marks {
  Marks(
    /// By scope.
    hosts: Dict(String, List(String)),
    /// By account and period.
    caps: Dict(#(String, String), Int),
    /// By tool.
    rules: Dict(String, List(String)),
    providers: Set(String),
    forgotten: List(String),
  )
}

pub type InvalidMark {
  InvalidMark
}

pub type Failure {
  Store(storage.Failure)
  Limit(usage.Refusal)
  Rule(approval_rules.Refusal)
}

pub fn empty() -> Marks {
  Marks(dict.new(), dict.new(), dict.new(), set.new(), [])
}

pub fn lines(
  database: pog.Connection,
) -> Result(List(List(String)), storage.Failure) {
  use hosts <- result.try(egress.every(database))
  use caps <- result.try(usage.limits(database))
  use rules <- result.try(approval_rules.list(database))
  use providers <- result.try(model_providers.all(database))
  use forgotten <- result.map(memory_erasure.deleted(database))
  list.flatten([
    list.map(hosts, fn(one) { ["hosts", one.0, ..one.1] }),
    list.map(caps, fn(cap) {
      ["cap", cap.account, cap.period, int.to_string(cap.limit_micro)]
    }),
    list.map(rules, fn(rule) { ["rule", rule.tool, ..rule.approvers] }),
    list.map(providers, fn(one) { ["provider", one.name] }),
    list.map(forgotten, fn(id) { ["forgotten", id] }),
  ])
}

/// The fields of one line. `InvalidMark` for a line of another kind and for one
/// that names what another line named.
pub fn read(marks: Marks, fields: List(String)) -> Result(Marks, InvalidMark) {
  case fields {
    ["hosts", scope, ..hosts] ->
      once(marks.hosts, scope, hosts)
      |> result.map(fn(hosts) { Marks(..marks, hosts:) })
    ["cap", account, period, micro] -> {
      use micro <- result.try(
        int.parse(micro) |> result.replace_error(InvalidMark),
      )
      once(marks.caps, #(account, period), micro)
      |> result.map(fn(caps) { Marks(..marks, caps:) })
    }
    ["rule", tool, ..approvers] ->
      once(marks.rules, tool, approvers)
      |> result.map(fn(rules) { Marks(..marks, rules:) })
    ["provider", name] ->
      Ok(Marks(..marks, providers: set.insert(marks.providers, name)))
    ["forgotten", id] -> Ok(Marks(..marks, forgotten: [id, ..marks.forgotten]))
    _ -> Error(InvalidMark)
  }
}

fn once(
  held: Dict(key, value),
  key: key,
  value: value,
) -> Result(Dict(key, value), InvalidMark) {
  case dict.has_key(held, key) {
    True -> Error(InvalidMark)
    False -> Ok(dict.insert(held, key, value))
  }
}

/// What it narrowed or deleted, for the terminal.
pub fn reconcile(
  transaction: pog.Connection,
  newer: Marks,
  actor: String,
) -> Result(String, Failure) {
  use hosts <- result.try(
    narrow_hosts(transaction, newer.hosts) |> result.map_error(Store),
  )
  use caps <- result.try(lower_caps(transaction, newer.caps))
  use rules <- result.try(keep_rules(transaction, newer.rules, actor))
  use providers <- result.try(
    remove_providers(transaction, newer.providers) |> result.map_error(Store),
  )
  use records <- result.try(
    memory_erasure.erase(transaction, memory_erasure.Named(newer.forgotten))
    |> result.map_error(Store),
  )
  use Nil <- result.map(
    erase.memory_evidence(transaction, records) |> result.map_error(Store),
  )
  "settings: "
  <> int.to_string(hosts)
  <> " host lists narrowed, "
  <> int.to_string(caps)
  <> " spending limits lowered, "
  <> int.to_string(rules)
  <> " approval rules restored, "
  <> int.to_string(list.length(providers))
  <> " model providers removed"
  <> named(providers)
  <> ", "
  <> int.to_string(list.length(records))
  <> " deleted memory records deleted again"
}

fn named(providers: List(String)) -> String {
  case providers {
    [] -> ""
    _ -> " (" <> string.join(providers, ", ") <> ")"
  }
}

/// A scope without a list has that of the company. Each scope gets the hosts
/// that both databases let it reach.
fn narrow_hosts(
  transaction: pog.Connection,
  newer: Dict(String, List(String)),
) -> Result(Int, storage.Failure) {
  use older <- result.try(egress.every(transaction))
  let older = dict.from_list(older)
  let reached = fn(lists: Dict(String, List(String)), scope) -> Option(
    List(String),
  ) {
    dict.get(lists, scope)
    |> result.lazy_or(fn() { dict.get(lists, egress.company) })
    |> option.from_result
  }
  // Teams first: they are judged by the lists as both files have them.
  let scopes =
    list.append(dict.keys(older), dict.keys(newer))
    |> list.unique
  list.try_fold(scopes, 0, fn(count, scope) {
    case sandbox.both(reached(older, scope), reached(newer, scope)) {
      None -> Ok(count)
      Some(hosts) ->
        case dict.get(older, scope) |> result.map(sorted) == Ok(sorted(hosts)) {
          True -> Ok(count)
          False ->
            egress.set(transaction, scope, Some(hosts))
            |> result.replace(count + 1)
        }
    }
  })
}

fn sorted(hosts: List(String)) -> List(String) {
  list.sort(hosts, string.compare)
}

fn lower_caps(
  transaction: pog.Connection,
  newer: Dict(#(String, String), Int),
) -> Result(Int, Failure) {
  use older <- result.try(usage.limits(transaction) |> result.map_error(Store))
  let older =
    dict.from_list(
      list.map(older, fn(cap) { #(#(cap.account, cap.period), cap.limit_micro) }),
    )
  let store = usage.limits_in(usage.postgres(transaction), transaction)
  list.try_fold(dict.to_list(newer), 0, fn(count, cap) {
    let #(#(account, period), limit) = cap
    case dict.get(older, #(account, period)) {
      Ok(held) if held <= limit -> Ok(count)
      Ok(_) | Error(Nil) ->
        usage.set_limit(store, account:, period:, limit_micro: Some(limit))
        |> result.replace(count + 1)
        |> result.map_error(Limit)
    }
  })
}

/// Each tool that either database names gets the approvers that both allow, by
/// its own rule or that of its server. A rule that was removed since the backup
/// stays: it only asks more.
fn keep_rules(
  transaction: pog.Connection,
  newer: Dict(String, List(String)),
  actor: String,
) -> Result(Int, Failure) {
  use older <- result.try(
    approval_rules.list(transaction) |> result.map_error(Store),
  )
  let newer_rules =
    list.map(dict.to_list(newer), fn(rule) {
      approval_rules.Rule(tool: rule.0, approvers: rule.1)
    })
  let tools =
    list.append(older, newer_rules)
    |> list.map(fn(rule) { rule.tool })
    |> list.unique
  list.try_fold(tools, 0, fn(count, tool) {
    case target(older, newer_rules, tool) {
      None -> Ok(count)
      Some(approvers) ->
        case list.contains(older, approval_rules.Rule(tool:, approvers:)) {
          True -> Ok(count)
          False ->
            approval_rules.put(transaction, tool:, approvers:, person: actor)
            |> result.replace(count + 1)
            |> result.map_error(Rule)
        }
    }
  })
}

/// Who may approve `tool` after the restore; nothing when the older rules stay.
/// Approvers that no rule may hold alone were replaced by the newer ones.
fn target(
  older: List(approval_rules.Rule),
  newer: List(approval_rules.Rule),
  tool: String,
) -> Option(List(String)) {
  use newer <- option.map(approval_rules.approvers(newer, tool))
  case approval_rules.approvers(older, tool) {
    None -> newer
    Some(older) -> {
      let both = list.filter(older, list.contains(newer, _))
      case approval_rules.checked(approval_rules.Rule(tool:, approvers: both)) {
        Ok(rule) -> rule.approvers
        Error(_) -> newer
      }
    }
  }
}

fn remove_providers(
  transaction: pog.Connection,
  newer: Set(String),
) -> Result(List(String), storage.Failure) {
  use older <- result.try(model_providers.all(transaction))
  let gone =
    list.map(older, fn(one) { one.name })
    |> list.filter(fn(name) { !set.contains(newer, name) })
  use _ <- result.map(
    list.try_each(gone, model_providers.remove(transaction, _)),
  )
  gone
}
