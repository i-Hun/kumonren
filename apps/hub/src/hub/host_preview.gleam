//// What the rules of hosts of sandboxes would let through, asked before they
//// are saved: of the hosts that were given and of those of the action log, what
//// each rule matches. It reads the rules as the launcher does.

import audit
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/sandbox_record
import pog
import sandbox
import storage

pub const usage = "preview-hosts 'RULE,RULE' [HOST[:PORT]...]"

/// The entries of each kind that are looked at.
const recent = 500

pub type Failure {
  Usage
  InvalidRule(rule: String)
  InvalidHost(host: String)
  LogNotRead(storage.Failure)
}

type Rule {
  Rule(written: String, hosts: List(sandbox.Host))
}

pub fn run(
  database: pog.Connection,
  arguments: List(String),
) -> Result(String, Failure) {
  case arguments {
    [text, ..given] -> {
      use rules <- result.try(read(text))
      use given <- result.try(list.try_map(given, host))
      use logged <- result.map(logged(database))
      report(rules, list.unique(list.append(given, logged)))
    }
    [] -> Error(Usage)
  }
}

pub fn describe(failure: Failure) -> String {
  case failure {
    Usage -> "usage: hub " <> usage
    InvalidRule(rule) -> "not a rule of a host: " <> rule
    InvalidHost(host) -> "not a host: " <> host
    LogNotRead(_) -> "database unavailable"
  }
}

fn read(text: String) -> Result(List(Rule), Failure) {
  string.split(text, ",")
  |> list.map(string.trim)
  |> list.filter(fn(rule) { rule != "" })
  |> list.try_map(fn(written) {
    sandbox.hosts(written)
    |> result.map(Rule(written, _))
    |> result.replace_error(InvalidRule(written))
  })
}

/// A host as the gate writes it: in lower case, with the port unless it is 443.
fn host(given: String) -> Result(String, Failure) {
  case sandbox.host_names(string.lowercase(given)) {
    Ok([one]) ->
      case string.contains(one, "*") {
        True -> Error(InvalidHost(given))
        False -> Ok(one)
      }
    Ok(_) | Error(_) -> Error(InvalidHost(given))
  }
}

/// The hosts that sandboxes asked for lately, refused or let through.
fn logged(database: pog.Connection) -> Result(List(String), Failure) {
  use entries <- result.map(
    list.try_map(["sandbox.network", "sandbox.connect"], fn(name) {
      let filter = audit.Filter(None, Some(name), None, None, None)
      audit.latest_actions(database, filter, below: None, limit: recent)
      |> result.map(fn(page) { page.0 })
      |> result.map_error(LogNotRead)
    }),
  )
  list.flatten(entries)
  |> list.filter_map(fn(entry) {
    case dict.get(entry.action.facts, "host") {
      // A digest or a word of the proxy is no host.
      Ok(audit.Code(host)) ->
        case sandbox_record.exact_host(host) {
          True -> Ok(host)
          False -> Error(Nil)
        }
      Ok(audit.Number(_)) | Error(Nil) -> Error(Nil)
    }
  })
  |> list.unique
  |> list.sort(string.compare)
}

fn report(rules: List(Rule), destinations: List(String)) -> String {
  let matches = fn(rule: Rule, destination) {
    sandbox.may_reach(rule.hosts, None, destination)
  }
  let by_rule =
    list.flat_map(rules, fn(rule) {
      case list.filter(destinations, matches(rule, _)) {
        [] -> [rule.written, "  none of the hosts below"]
        found -> [rule.written, ..list.map(found, string.append("  ", _))]
      }
    })
  let rest =
    list.filter(destinations, fn(destination) {
      !list.any(rules, matches(_, destination))
    })
  let unmatched = case rest {
    [] -> []
    _ -> ["matched by no rule:", ..list.map(rest, string.append("  ", _))]
  }
  list.append(by_rule, unmatched) |> string.join("\n")
}
