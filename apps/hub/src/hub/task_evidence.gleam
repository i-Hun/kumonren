//// Only an exact first line reserves a team card for review with evidence.
//// The criteria and the evidence live in the body and attempt result as before.

import egress
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/uri
import task_assignments
import tasks

/// The second line of an opted-in card is the member's configuration.
pub fn automatic(body: String) -> Bool {
  case body {
    "[agent-review]" | "[agent-review]\n" <> _ | "[agent-review]\r\n" <> _ ->
      True
    _ -> False
  }
}

pub fn criteria(body: String) -> Option(String) {
  case body {
    "[agent-review]" -> Some("")
    "[agent-review]\n" <> rest | "[agent-review]\r\n" <> rest ->
      case string.split_once(rest, "\n") {
        Ok(#(_, text)) -> Some(text)
        Error(Nil) -> Some("")
      }
    _ -> evidence_required(body)
  }
}

/// A stored card without the opt-in flag sees the prefix as ordinary text.
pub fn criteria_for(body: String, agent_review: Bool) -> Option(String) {
  case agent_review {
    True -> criteria(body)
    False -> evidence_required(body)
  }
}

fn evidence_required(body: String) -> Option(String) {
  case body {
    "[evidence-required]" <> rest ->
      case rest {
        "" -> Some("")
        "\n" <> text | "\r\n" <> text -> Some(text)
        _ -> None
      }
    _ -> None
  }
}

pub fn required(body: String) -> Bool {
  option.is_some(criteria(body))
}

pub fn required_for(body: String, agent_review: Bool) -> Bool {
  option.is_some(criteria_for(body, agent_review))
}

pub fn check_criteria(
  body: String,
  has_goal: Bool,
) -> Result(Nil, tasks.Refusal) {
  check_criteria_for(body, has_goal, automatic(body))
}

pub fn check_criteria_for(
  body: String,
  has_goal: Bool,
  agent_review: Bool,
) -> Result(Nil, tasks.Refusal) {
  case criteria_for(body, agent_review) {
    Some(text) if !has_goal ->
      case string.trim(text) {
        "" -> Error(tasks.Invalid("criterion"))
        _ -> Ok(Nil)
      }
    Some(_) | None -> Ok(Nil)
  }
}

/// Neither form of required evidence may bypass the review transition.
pub fn check_review(
  body: String,
  acceptance: task_assignments.Acceptance,
) -> Result(Nil, tasks.Refusal) {
  check_review_for(body, acceptance, automatic(body))
}

pub fn check_review_for(
  body: String,
  acceptance: task_assignments.Acceptance,
  agent_review: Bool,
) -> Result(Nil, tasks.Refusal) {
  case
    required_for(body, agent_review)
    && acceptance != task_assignments.needs_review
  {
    True -> Error(tasks.Invalid("evidence_review"))
    False -> Ok(Nil)
  }
}

pub const instruction =
  "Evidence required for human review. In your final answer include at least one standalone line with actual evidence: Test result: followed by the test output, Screenshot: https://... or Pull request: https://... Use a single HTTPS link with a domain name and no credentials. No part of the domain name may start with xn-- (in any case)."

pub fn for_card(body: String) -> String {
  for_card_for(body, automatic(body))
}

pub fn for_card_for(body: String, agent_review: Bool) -> String {
  let _ = body
  case agent_review {
    True -> string.replace(instruction, "human review", "agent review")
    False -> instruction
  }
}

pub fn present(text: String) -> Bool {
  string.split(text, "\n")
  |> list.any(fn(line) {
    case string.trim(line) {
      "Test result: " <> output -> string.trim(output) != ""
      "Screenshot: " <> url | "Pull request: " <> url ->
        // Gleam trims next-line and direction marks that JavaScript keeps.
        // A line break between the label and URL also hides the link in the UI.
        !list.any(["\u{0085}", "\u{200e}", "\u{200f}"], string.contains(line, _))
        && !list.any(["\r", "\u{2028}", "\u{2029}"], string.contains(url, _))
        && attachment(string.trim(url))
      _ -> False
    }
  })
}

/// Check the address without resolving it or fetching anything.
fn attachment(url: String) -> Bool {
  case url, uri.parse(url) {
    "https://" <> _, Ok(uri.Uri(host: Some(host), userinfo: None, port:, ..)) -> {
      let valid_port = case port {
        None -> !string.starts_with(url, "https://" <> host <> ":")
        Some(number) -> number > 0 && number <= 65_535
      }
      let host = string.lowercase(host)
      valid_port
      && egress.names(host) == Ok([host])
      && !string.contains(host, "*")
      && supported_labels(host)
    }
    _, _ -> False
  }
}

/// Exclude encoded labels rather than relying on browser-specific IDNA parsing.
fn supported_labels(host: String) -> Bool {
  let labels = string.split(host, ".")
  !list.any(labels, string.starts_with(_, "xn--")) && !hex_ending(labels)
}

/// DNS validation already rejects decimal endings. Browsers also treat a
/// final hexadecimal label as an IPv4 number, even `0x` alone.
fn hex_ending(labels: List(String)) -> Bool {
  case list.last(labels) {
    Ok("0x" <> digits) ->
      list.all(string.to_graphemes(digits), string.contains(
        "0123456789abcdef",
        _,
      ))
    _ -> False
  }
}
