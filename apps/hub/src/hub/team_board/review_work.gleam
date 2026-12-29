//// The member chooses the work and the agents. A submission cannot supply
//// a policy, a missing pin, or a replacement for one of its fields.

import change_github
import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

pub type Work {
  Legacy(reviewer: String)
  ResultCheck(verifier: String)
  Change(verifier: String, reviewer: String, pin: String)
}

pub type Gate {
  Verify(agent: String)
  Review(agent: String)
}

pub fn gates(work: Work) -> List(Gate) {
  case work {
    Legacy(agent) -> [Review(agent)]
    ResultCheck(agent) -> [Verify(agent)]
    Change(verifier, reviewer, _) -> [Verify(verifier), Review(reviewer)]
  }
}

pub fn class(work: Work) -> String {
  case work {
    Legacy(_) -> "legacy"
    ResultCheck(_) -> "result"
    Change(..) -> "change"
  }
}

pub fn pin(work: Work) -> Option(String) {
  case work {
    Change(pin:, ..) -> Some(pin)
    Legacy(_) | ResultCheck(_) -> None
  }
}

/// Previously ignored fields on stored single-review cards stay inert.
pub fn decoder(
  legacy: Bool,
  line: String,
  checks: Int,
) -> decode.Decoder(Work) {
  case legacy {
    True -> legacy_decoder()
    False -> {
      use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
      let size = dict.size(fields)
      let invalid = decode.failure(Legacy(""), "review work class")
      // The JSON decoder collapses duplicate keys. Count all string tokens
      // (keys, agent names, checks and pins) in this closed, flat schema.
      let parts =
        line
        |> string.replace("\\\\", "")
        |> string.replace("\\\"", "")
        |> string.split("\"")
        |> list.length
      let values = { parts - 1 } / 2 - size - checks
      let artifact = case dict.has_key(fields, "artifact") {
        True -> 1
        False -> 0
      }
      // A standing change holds five keys and three strings of its own.
      let #(change, inside) = case dict.has_key(fields, "change") {
        True -> #(1, 8)
        False -> #(0, 0)
      }
      case dict.has_key(fields, "work_class") {
        False
          if size - artifact - change == 5 && values - artifact - inside == 1
        -> legacy_decoder()
        False -> invalid
        True -> {
          use kind <- decode.field("work_class", decode.string)
          use verifier <- decode.field("verifier", decode.string)
          case kind {
            "result" if size == 6 && values == 2 ->
              decode.success(ResultCheck(verifier))
            "change" if size == 10 && values == 5 -> {
              use reviewer <- decode.field("reviewer", decode.string)
              use repo <- decode.field("repo", decode.string)
              use pull <- decode.field("pull", decode.int)
              use head <- decode.field("head_sha", decode.string)
              case
                verifier != reviewer
                && repository(repo)
                && pull > 0
                && change_github.sha(head)
                && head != string.repeat("0", 40)
              {
                False -> invalid
                True -> {
                  let pin =
                    "Change: "
                    <> repo
                    <> "#"
                    <> int.to_string(pull)
                    <> "@"
                    <> head
                  decode.success(Change(verifier, reviewer, pin))
                }
              }
            }
            _ -> invalid
          }
        }
      }
    }
  }
}

fn legacy_decoder() -> decode.Decoder(Work) {
  use reviewer <- decode.field("reviewer", decode.string)
  decode.success(Legacy(reviewer))
}

fn repository(repo: String) -> Bool {
  case string.split(repo, "/") {
    [owner, name] -> component(owner) && component(name)
    _ -> False
  }
}

fn component(name: String) -> Bool {
  name != ""
  && string.code_unit_size(name) <= 100
  && !string.starts_with(name, ".")
  && !string.contains(name, "..")
  && list.all(string.to_graphemes(name), string.contains(
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-",
    _,
  ))
}

pub fn matches(work: Work, text: String) -> Bool {
  case work {
    Legacy(_) | ResultCheck(_) -> True
    Change(pin:, ..) -> {
      let lines =
        string.split(text, "\n")
        |> list.map(string.trim)
        |> list.filter(string.starts_with(_, "Change:"))
      lines == [pin]
    }
  }
}
