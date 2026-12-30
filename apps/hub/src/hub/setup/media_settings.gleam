//// The optional OpenAI-compatible servers for transcription and speech. Web
//// setup can only select an endpoint already trusted by the operator.

import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri

type Get =
  fn(String) -> Option(String)

pub type Service {
  Transcription
  Speech
}

pub type Choice {
  Choice(service: Service, provider: Option(Provider))
}

pub type Invalid {
  Invalid(setting: String)
}

pub type Provider {
  Provider(
    url: String,
    model: String,
    key: Option(String),
    voice: String,
    price: Int,
  )
}

const openai = "https://api.openai.com/v1"

fn name(service: Service, suffix: String) -> String {
  case service {
    Transcription -> "KUMONREN_TRANSCRIPTION_" <> suffix
    Speech -> "KUMONREN_SPEECH_" <> suffix
  }
}

pub fn endpoints(trusted: Get) -> List(String) {
  let custom =
    trusted("KUMONREN_MEDIA_SETUP_URLS")
    |> option.unwrap("")
    |> string.split(",")
    |> list.map(string.trim)
  [
    openai,
    value(trusted, Speech, "URL"),
    value(trusted, Transcription, "URL"),
    ..custom
  ]
  |> list.filter(plain_url)
  |> list.unique
}

fn plain_url(url: String) -> Bool {
  case uri.parse(url) {
    Ok(uri.Uri(
      scheme: Some(scheme),
      host: Some(host),
      userinfo: None,
      query: None,
      fragment: None,
      ..,
    )) -> host != "" && { scheme == "https" || scheme == "http" }
    _ -> False
  }
}

fn value(get: Get, service: Service, suffix: String) -> String {
  option.unwrap(get(name(service, suffix)), "")
}

pub fn settings(
  trusted: Get,
  current: Get,
  choice: Choice,
) -> Result(List(#(String, String)), Invalid) {
  let service = choice.service
  let fields = fn(url, model, key, voice, price) {
    let voice = case service {
      Speech -> [#(name(service, "VOICE"), voice)]
      Transcription -> []
    }
    [
      #(name(service, "URL"), url),
      #(name(service, "MODEL"), model),
      #(name(service, "KEY"), key),
      #(name(service, "PRICE"), price),
      ..voice
    ]
  }
  case choice.provider {
    None -> Ok(fields("", "", "", "", ""))
    Some(provider) -> {
      let url = provider.url
      use _ <- result.try(case list.contains(endpoints(trusted), url) {
        True -> Ok(Nil)
        False -> Error(Invalid(name(service, "URL")))
      })
      let same_url = url == value(current, service, "URL")
      let saved_key = value(current, service, "KEY")
      use key <- result.map(case provider.key {
        Some(key) if key != "" -> Ok(key)
        _ if same_url && saved_key != "" -> Ok(saved_key)
        _ -> Error(Invalid(name(service, "KEY")))
      })
      // Save the key and address together even if the key did not change.
      fields(
        url,
        string.trim(provider.model),
        key,
        string.trim(provider.voice),
        int.to_string(provider.price),
      )
    }
  }
}

pub fn state(get: Get, service: Service) -> json.Json {
  let url = value(get, service, "URL")
  let safe = case plain_url(url) {
    True -> url
    False -> ""
  }
  json.object([
    #("url", json.string(safe)),
    #("model", json.string(value(get, service, "MODEL"))),
    #("voice", json.string(value(get, service, "VOICE"))),
    #(
      "price",
      json.int(int.parse(value(get, service, "PRICE")) |> result.unwrap(0)),
    ),
    #("key_set", json.bool(value(get, service, "KEY") != "")),
  ])
}

pub fn decoder() -> Decoder(Choice) {
  use service <- decode.field(
    "service",
    decode.then(decode.string, fn(kind) {
      case kind {
        "speech" -> decode.success(Speech)
        "transcription" -> decode.success(Transcription)
        _ -> decode.failure(Transcription, "MediaService")
      }
    }),
  )
  use enabled <- decode.field("enabled", decode.bool)
  case enabled {
    False -> decode.success(Choice(service, None))
    True -> {
      use url <- decode.field("url", decode.string)
      use model <- decode.field("model", decode.string)
      use voice <- decode.optional_field("voice", "", decode.string)
      use key <- decode.optional_field(
        "key",
        None,
        decode.map(decode.string, Some),
      )
      use price <- decode.field("price", decode.int)
      decode.success(Choice(
        service,
        Some(Provider(url:, model:, key:, voice:, price:)),
      ))
    }
  }
}
