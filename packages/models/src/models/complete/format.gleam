//// Which format a provider is asked in.

import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import models/complete/anthropic
import models/complete/native
import models/complete/openai
import models/complete/responses
import models/outbound
import models/ports

pub type Format {
  /// Chat completions, which most servers and gateways understand.
  Chat
  /// The Messages API of Anthropic.
  Messages
  /// The Responses API of OpenAI.
  Responses
}

pub fn is_native(format: Format) -> Bool {
  format != Chat
}

/// The two publishers of a format of their own serve it at one address. Any
/// other address gets chat completions.
pub fn of_address(url: String) -> Format {
  let host = case uri.parse(url) {
    Ok(uri.Uri(host: Some(host), ..)) -> string.lowercase(host)
    Ok(uri.Uri(host: None, ..)) | Error(Nil) -> ""
  }
  case host {
    "api.anthropic.com" -> Messages
    "api.openai.com" -> Responses
    _ -> Chat
  }
}

/// By the word of a setting; "" leaves it to the address.
pub fn named(name: String, url: String) -> Option(Format) {
  case name {
    "" -> Some(of_address(url))
    "chat" -> Some(Chat)
    "anthropic" -> Some(Messages)
    "responses" -> Some(Responses)
    _ -> None
  }
}

pub fn provider(
  format: Format,
  url url: String,
  key key: String,
  timeout_ms timeout_ms: Int,
  effort effort: String,
  plan plan: List(String),
) -> Result(ports.Provider, outbound.Invalid) {
  case format {
    Chat ->
      openai.endpoint(url:, key:, timeout_ms:, effort:, plan:)
      |> result.map(openai.provider)
    Messages ->
      native.provider(anthropic.format(), url:, key:, timeout_ms:, effort:)
    Responses ->
      native.provider(responses.format(), url:, key:, timeout_ms:, effort:)
  }
}
