import exception
import gleam/bytes_tree
import gleam/dict
import gleam/erlang/process
import gleam/http.{Get, Put}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/api_session_support
import hub/context
import hub/openapi
import hub/setup/environment
import hub/setup/flow
import hub/setup_support
import hub/setup_vault
import hub/support
import installation
import mist
import wisp/simulate

const path = "/api/v1/setup/media"

const speech_key = "test-speech-credential"

const transcription_key = "test-transcription-credential"

pub fn personal_media_choices_are_sealed_and_used_by_both_adapters_test() -> Nil {
  let seen = process.new_subject()
  use url <- provider(seen)
  use database <- support.with_database
  let get = fn(name) {
    case name {
      "KUMONREN_MEDIA_SETUP_URLS" -> Some(url)
      _ -> setup_support.settings()(name)
    }
  }
  let assert Ok(seals) = setup_vault.seals(get)
  let assert Ok(before) = installation.load(database, seals)
  let names = [
    "KUMONREN_SPEECH_URL", "KUMONREN_SPEECH_KEY", "KUMONREN_SPEECH_MODEL",
    "KUMONREN_SPEECH_VOICE", "KUMONREN_SPEECH_PRICE",
    "KUMONREN_TRANSCRIPTION_URL", "KUMONREN_TRANSCRIPTION_KEY",
    "KUMONREN_TRANSCRIPTION_MODEL", "KUMONREN_TRANSCRIPTION_PRICE",
  ]
  use <- exception.defer(fn() {
    let assert Ok(current) = installation.load(database, seals)
    case current.values == before.values {
      True -> Nil
      False -> {
        let values =
          dict.to_list(before.values)
          |> list.filter(fn(pair) { list.contains(names, pair.0) })
        let assert Ok(_) =
          installation.save(database, seals, replaced: names, values:)
        Nil
      }
    }
  })
  let setup =
    flow.Setup(
      environment: get,
      load: fn() {
        installation.load(database, seals)
        |> result.map(fn(stored) {
          flow.Stored(
            stored.values,
            stored.closed,
            stored.revision,
            stored.applied,
          )
        })
        |> result.replace_error(flow.StoreDown)
      },
      store: fn(values) {
        installation.save(database, seals, replaced: [], values:)
        |> result.replace_error(flow.StoreDown)
      },
      store_checked: fn(_, _, _) { panic as "not a Langfuse save" },
      probe: fn(_) { Ok(Nil) },
      probe_langfuse: fn(_) { panic as "not a Langfuse check" },
      restart: fn() { Nil },
    )
  let hub =
    context.build(database, support.configuration(), None)
    |> setup_support.with_setup(setup)
  let local = api_session_support.sign_in(hub)
  let signed = api_session_support.ask(local, Put, path)
  let put = fn(fields) {
    signed
    |> api_session_support.with_key(local.form_key)
    |> simulate.json_body(json.object(fields))
    |> support.send(hub, _)
  }
  let speech =
    choice("speech", url, "voice-model", [
      #("voice", json.string("sample-voice")),
      #("key", json.string(speech_key)),
    ])
  let #(company, member, _) = api_session_support.company(hub, "Media member")
  let request =
    api_session_support.ask(member, Put, path)
    |> api_session_support.with_key(member.form_key)
    |> simulate.json_body(json.object(speech))
  assert support.send(company, request).0 == 404
  assert support.send(hub, simulate.json_body(signed, json.object(speech))).0
    == 403
  assert put(
      choice("speech", "http://169.254.169.254/v1", "model", [
        #("voice", json.string("v")),
        #("key", json.string(speech_key)),
      ]),
    ).0
    == 422
  assert put(speech).0 == 202
  assert put(
      choice("speech", "https://api.openai.com/v1", "model", [
        #("voice", json.string("v")),
      ]),
    ).0
    == 422
  assert put(
      choice("speech", url, "new-voice-model", [
        #("voice", json.string("sample-voice")),
      ]),
    ).0
    == 202
  assert put(
      choice("transcription", url, "transcript-model", [
        #("key", json.string(transcription_key)),
      ]),
    ).0
    == 202

  let #(status, body) =
    support.send(hub, api_session_support.ask(local, Get, "/api/v1/setup"))
  assert status == 200
  assert !string.contains(body, speech_key)
  assert !string.contains(body, transcription_key)
  assert openapi.at(openapi.parse(body), ["speech", "key_set"])
    == openapi.Flag(True)
  let assert Ok(saved) = installation.load(database, seals)
  let reject = fn(_, _) { Error(installation.unsealable) }
  let assert Ok(locked) =
    installation.load(database, installation.seals(reject, reject))
  assert list.contains(locked.closed, "KUMONREN_SPEECH_KEY")
  let assert Ok(effective) =
    environment.use_stored(get, saved.values, fn() { Nil })
  let assert Some(speaker) = effective.media.speaker
  let assert Some(transcriber) = effective.media.transcriber
  assert speaker.model == "new-voice-model"
  assert transcriber.model == "transcript-model"
  let assert Ok(_) = speaker.send("hello")
  assert transcriber.send(<<"RIFF">>) == Ok("spoken words")
  assert process.receive(seen, 1000)
    == Ok(#("/v1/audio/speech", "Bearer " <> speech_key))
  assert process.receive(seen, 1000)
    == Ok(#("/v1/audio/transcriptions", "Bearer " <> transcription_key))
  assert put([
      #("service", json.string("speech")),
      #("enabled", json.bool(False)),
    ]).0
    == 202
  let assert Ok(saved) = installation.load(database, seals)
  let assert Ok(effective) =
    environment.use_stored(get, saved.values, fn() { Nil })
  assert effective.media.speaker == None
  assert option_configured(effective.media.transcriber)
}

fn option_configured(value: option.Option(a)) -> Bool {
  case value {
    Some(_) -> True
    None -> False
  }
}

fn choice(
  service: String,
  url: String,
  model: String,
  rest: List(#(String, json.Json)),
) -> List(#(String, json.Json)) {
  [
    #("service", json.string(service)),
    #("enabled", json.bool(True)),
    #("url", json.string(url)),
    #("model", json.string(model)),
    #("price", json.int(6000)),
    ..rest
  ]
}

fn provider(
  seen: process.Subject(#(String, String)),
  run: fn(String) -> Nil,
) -> Nil {
  let port = process.new_subject()
  let handler = fn(incoming) {
    let auth =
      request.get_header(incoming, "authorization") |> result.unwrap("")
    process.send(seen, #(incoming.path, string.trim(auth)))
    let #(kind, body) = case incoming.path {
      "/v1/audio/speech" -> #("audio/mpeg", "ID3synthetic")
      _ -> #("application/json", "{\"text\":\"spoken words\"}")
    }
    response.new(200)
    |> response.set_header("content-type", kind)
    |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
  }
  let assert Ok(server) =
    mist.new(handler)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  use <- exception.defer(fn() {
    process.unlink(server.pid)
    process.send_abnormal_exit(server.pid, "done")
  })
  let assert Ok(at) = process.receive(port, 5000)
  run("http://127.0.0.1:" <> int.to_string(at) <> "/v1")
}
