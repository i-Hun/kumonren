//// The sign-in with a ChatGPT account against a provider on this computer that
//// signs its ID tokens with a real RSA key.

import cli/chatgpt
import cli/chatgpt_files as files
import cli/chatgpt_grant.{type Provider, Provider} as grant
import cli/command
import ffi
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import gleam/uri
import mist
import shellout
import simplifile

const root = "build/chatgpt-test"

type Asked {
  Asked(path: String, form: List(#(String, String)))
}

/// What the stand-in answers, told by the test before it is asked.
type Answer {
  Answer(status: Int, body: String)
}

fn openssl(with: List(String)) -> String {
  let assert Ok(said) =
    shellout.command(run: "openssl", with:, in: root, opt: [])
  said
}

fn url64(text: String) -> String {
  bit_array.base64_url_encode(bit_array.from_string(text), False)
}

/// The key set of a new key.
fn keys() -> String {
  let assert Ok(Nil) = simplifile.create_directory_all(root)
  let _ = openssl(["genrsa", "-out", "key.pem", "2048"])
  let said = openssl(["rsa", "-in", "key.pem", "-noout", "-modulus"])
  let assert Ok(#(_, hex)) = string.split_once(string.trim(said), "=")
  let assert Ok(modulus) = bit_array.base16_decode(hex)
  json.to_string(
    json.object([
      #(
        "keys",
        json.preprocessed_array([
          json.object([
            #("kid", json.string("k1")),
            #("kty", json.string("RSA")),
            #("n", json.string(bit_array.base64_url_encode(modulus, False))),
            #("e", json.string("AQAB")),
          ]),
        ]),
      ),
    ]),
  )
}

fn id_token(issuer: String, client: String, nonce: String) -> String {
  let signed =
    url64("{\"alg\":\"RS256\",\"kid\":\"k1\"}")
    <> "."
    <> url64(
      json.to_string(
        json.object([
          #("iss", json.string(issuer)),
          #("aud", json.preprocessed_array([json.string(client)])),
          #("exp", json.int(9_999_999_999)),
          #("nonce", json.string(nonce)),
          #("sub", json.string("person-1")),
          #("email", json.string("person@example.com")),
        ]),
      ),
    )
  let assert Ok(Nil) = simplifile.write(root <> "/signed", signed)
  let _ =
    openssl(["dgst", "-sha256", "-sign", "key.pem", "-out", "sig", "signed"])
  let assert Ok(signature) = simplifile.read_bits(root <> "/sig")
  signed <> "." <> bit_array.base64_url_encode(signature, False)
}

fn token_answer(access: String, refresh: String, more: String) -> String {
  "{\"access_token\":\""
  <> access
  <> "\",\"refresh_token\":\""
  <> refresh
  <> "\",\"expires_in\":3600"
  <> more
  <> "}"
}

/// A provider whose token endpoint answers what `answers` holds next.
fn serve(
  seen: Subject(Asked),
  answers: Subject(Subject(Answer)),
  keys: String,
) -> Int {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(asked) {
      let answer = case request.path_segments(asked) {
        ["keys"] -> Answer(200, keys)
        [path] -> {
          let assert Ok(read) = mist.read_body(asked, 100_000)
          let assert Ok(text) = bit_array.to_string(read.body)
          let assert Ok(form) = uri.parse_query(text)
          process.send(seen, Asked(path, form))
          let reply = process.new_subject()
          process.send(answers, reply)
          let assert Ok(answer) = process.receive(reply, within: 10_000)
          answer
        }
        _ -> Answer(404, "")
      }
      response.new(answer.status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(answer.body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  number
}

fn provider(port: Int, callback: Int) -> Provider {
  let issuer = "http://127.0.0.1:" <> int.to_string(port)
  Provider(
    issuer:,
    authorize: issuer <> "/authorize",
    token: issuer <> "/token",
    revoke: issuer <> "/revoke",
    keys: issuer <> "/keys",
    port: callback,
  )
}

/// Runs the stand-in beside the code under test: each entry answers one request.
fn script(
  answers: List(fn(Asked) -> Answer),
  keys: String,
) -> #(Int, Subject(Asked)) {
  let seen = process.new_subject()
  let ready = process.new_subject()
  process.spawn(fn() {
    let replies = process.new_subject()
    let asked = process.new_subject()
    process.send(ready, serve(asked, replies, keys))
    list.each(answers, fn(answer) {
      let assert Ok(request) = process.receive(asked, within: 20_000)
      let assert Ok(reply) = process.receive(replies, within: 20_000)
      process.send(seen, request)
      process.send(reply, answer(request))
    })
    process.sleep_forever()
  })
  let assert Ok(port) = process.receive(ready, within: 20_000)
  #(port, seen)
}

fn field(fields: List(#(String, String)), name: String) -> String {
  list.key_find(fields, name) |> result.unwrap("")
}

fn address_fields(address: String) -> List(#(String, String)) {
  let assert Ok(#(_, query)) = string.split_once(address, "?")
  let assert Ok(fields) = uri.parse_query(query)
  fields
}

/// The browser of the person: it goes to the callback with a code.
fn browser(
  callback: Int,
  issued: String,
  asked: Subject(List(#(String, String))),
) -> fn(String) -> Nil {
  fn(address) {
    let fields = address_fields(address)
    process.send(asked, fields)
    let query =
      uri.query_to_string([
        #("code", "code-1"),
        #("state", field(fields, "state")),
        #("client_id", issued),
      ])
    process.spawn(fn() {
      ffi.http_request(
        ffi.HttpGet,
        url: "http://127.0.0.1:"
          <> int.to_string(callback)
          <> "/auth/callback?"
          <> query,
        headers: [],
        timeout_ms: 5000,
      )
    })
    Nil
  }
}

fn fresh(name: String) -> String {
  let directory = root <> "/" <> name
  let _ = simplifile.delete(directory)
  directory
}

fn read(path: String) -> String {
  let assert Ok(text) = simplifile.read(path)
  text
}

pub fn a_sign_in_serves_the_token_and_renewal_replaces_it_test() -> Nil {
  let keys = keys()
  let directory = fresh("sign-in")
  // The stand-in runs in a process of its own: it learns these from files.
  let said = fn(name, value) {
    let assert Ok(Nil) = simplifile.write(root <> "/" <> name, value)
    Nil
  }
  let answers = [
    fn(_) {
      let nonce = read(root <> "/nonce")
      let issuer = read(root <> "/issuer")
      Answer(
        200,
        token_answer(
          "access-1",
          "refresh-1",
          ",\"scope\":\"openid chatgpt.tokens.use.direct\",\"id_token\":\""
            <> id_token(issuer, "oaiapp_1", nonce)
            <> "\"",
        ),
      )
    },
    fn(_) { Answer(200, token_answer("access-2", "refresh-2", "")) },
    fn(_) { Answer(200, "") },
  ]
  let #(port, seen) = script(answers, keys)
  let provider = provider(port, 14_597)
  let asked = process.new_subject()
  said("issuer", provider.issuer)
  let assert Ok(kept) = files.load(directory)
  let browse = browser(14_597, "oaiapp_1", asked)
  let assert Ok(served) =
    chatgpt.sign_in(provider, directory, kept, fn(address) {
      let fields = address_fields(address)
      said("nonce", field(fields, "nonce"))
      browse(address)
    })
  assert served == chatgpt.Served("person@example.com", 3600)
  // Nothing listens for a second callback.
  assert ffi.http_request(
      ffi.HttpGet,
      url: "http://127.0.0.1:14597/auth/callback",
      headers: [],
      timeout_ms: 1000,
    )
    == Error(ffi.HttpUnreachable)

  let assert Ok(fields) = process.receive(asked, within: 1000)
  assert field(fields, "client_id") == "dynamic_agent_client"
  assert field(fields, "agent_name_hint") == "Kumonren"
  assert field(fields, "ext_agent_host_id") == kept.host_id
  assert field(fields, "code_challenge_method") == "S256"
  let assert Ok(exchange) = process.receive(seen, within: 1000)
  assert field(exchange.form, "client_id") == "oaiapp_1"
  assert field(exchange.form, "code") == "code-1"

  assert read(files.served_file(directory)) == "access-1"
  let assert Ok(info) = simplifile.file_info(files.record_file(directory))
  assert simplifile.file_info_permissions_octal(info) == 0o600
  let assert Ok(info) = simplifile.file_info(files.served_file(directory))
  assert simplifile.file_info_permissions_octal(info) == 0o600
  // The gateway sees the access token and nothing else.
  assert simplifile.read_directory(directory <> "/serve")
    == Ok(["access-token"])

  let assert Ok(_) = chatgpt.renew(provider, directory)
  let assert Ok(renewal) = process.receive(seen, within: 1000)
  assert field(renewal.form, "grant_type") == "refresh_token"
  assert field(renewal.form, "refresh_token") == "refresh-1"
  assert read(files.served_file(directory)) == "access-2"
  let assert Ok(kept) = files.load(directory)
  assert kept.refresh_token == "refresh-2"

  assert chatgpt.sign_out(provider, directory) == Ok(True)
  let assert Ok(revocation) = process.receive(seen, within: 1000)
  assert revocation.path == "revoke"
  assert field(revocation.form, "token") == "refresh-2"
  assert simplifile.is_file(files.served_file(directory)) == Ok(False)
  let assert Ok(kept) = files.load(directory)
  assert #(kept.client_id, kept.refresh_token) == #("oaiapp_1", "")
}

pub fn a_refused_refresh_token_ends_the_sign_in_and_an_outage_does_not_test() -> Nil {
  let directory = fresh("refused")
  let kept = grant.Kept("urn:uuid:h", "oaiapp_1", "s", "e", "i", "refresh-1")
  let assert Ok(Nil) = files.save(directory, kept)
  let assert Ok(Nil) = files.serve(directory, "access-1")
  let #(port, _) =
    script(
      [
        fn(_) { Answer(503, "") },
        // A proxy in front of the provider refuses, not the provider.
        fn(_) { Answer(403, "<html>blocked</html>") },
        fn(_) { Answer(400, "{\"error\":\"invalid_grant\"}") },
      ],
      "",
    )
  let provider = provider(port, 14_598)
  assert chatgpt.renew(provider, directory) == Error(chatgpt.Unanswered)
  assert chatgpt.renew(provider, directory) == Error(chatgpt.Unanswered)
  assert read(files.served_file(directory)) == "access-1"
  assert chatgpt.renew(provider, directory)
    == Error(chatgpt.SignedOut("invalid_grant"))
  assert simplifile.is_file(files.served_file(directory)) == Ok(False)
  let assert Ok(kept) = files.load(directory)
  assert #(kept.client_id, kept.refresh_token) == #("oaiapp_1", "")
}

pub fn an_id_token_holds_only_for_its_key_client_and_nonce_test() -> Nil {
  let keys = keys()
  let provider = grant.openai()
  let token = id_token(provider.issuer, "client", "nonce")
  let check = fn(token, keys, client, nonce, now_s) {
    grant.identity(token, keys, provider, client, nonce, now_s:)
  }
  assert check(token, keys, "client", "nonce", 0)
    == Ok(#("person-1", "person@example.com"))
  let refused = Error(grant.Untrusted("id_token"))
  assert check(token, keys, "other", "nonce", 0) == refused
  assert check(token, keys, "client", "other", 0) == refused
  assert check(token, keys, "client", "nonce", 10_000_000_100) == refused
  let assert [header, _, signature] = string.split(token, ".")
  let forged = header <> "." <> url64("{\"sub\":\"x\"}") <> "." <> signature
  assert check(forged, keys, "client", "nonce", 0) == refused
  assert check(token, "{\"keys\":[]}", "client", "nonce", 0) == refused
}

pub fn a_callback_of_another_attempt_and_a_sign_in_without_the_plan_are_refused_test() -> Nil {
  let attempt = grant.new_attempt()
  let kept = grant.Kept("h", "", "", "", "", "")
  assert grant.callback("code=c&state=other&client_id=a", kept, attempt)
    == Error(grant.Untrusted("state"))
  let state = "state=" <> attempt.state
  assert grant.callback("error=access_denied&" <> state, kept, attempt)
    == Error(grant.Denied("access_denied"))
  assert grant.callback("code=c&" <> state, kept, attempt)
    == Error(grant.Untrusted("client_id"))
  let registered = grant.Kept(..kept, client_id: "oaiapp_1")
  assert grant.callback("code=c&client_id=b&" <> state, registered, attempt)
    == Error(grant.Untrusted("client_id"))
  assert grant.callback("code=c&" <> state, registered, attempt)
    == Ok(#("c", "oaiapp_1"))
  assert grant.granted("openid email", renewal: False)
    == Error(grant.NoPlanScope)
  assert grant.granted("", renewal: True) == Ok(Nil)
  assert grant.granted("openid", renewal: True) == Error(grant.NoPlanScope)
}

pub fn the_command_takes_a_directory_test() -> Nil {
  assert command.parse(["chatgpt", "plan"]) == Ok(command.Chatgpt("plan"))
  assert command.parse(["chatgpt", "logout", "plan"])
    == Ok(command.ChatgptSignOut("plan"))
  assert command.parse(["chatgpt"]) == Error(command.WrongArguments("chatgpt"))
}

pub fn a_sign_out_of_a_directory_without_a_sign_in_says_so_test() -> Nil {
  let directory = fresh("nothing")
  assert chatgpt.sign_out(grant.openai(), directory)
    == Error(chatgpt.NotKept(files.record_file(directory)))
  assert simplifile.is_directory(directory) == Ok(False)
}

pub fn a_hub_that_does_not_answer_is_told_from_one_of_a_company_test() -> Nil {
  assert chatgpt.one_person("http://127.0.0.1:1")
    == Error(chatgpt.HubSilent("http://127.0.0.1:1"))
  let assert Error(chatgpt.NotPersonal(_)) =
    chatgpt.one_person("https://hub.example.com")
  Nil
}

pub fn a_renewal_is_due_by_the_wall_clock_test() -> Nil {
  // Looked at again within a minute, so that a sleep of the computer, which
  // timers do not count, delays a renewal by no more than that.
  assert chatgpt.pause_ms(due_ms: 3_000_000, now_ms: 0) == 60_000
  assert chatgpt.pause_ms(due_ms: 3_000_000, now_ms: 2_990_000) == 10_000
  assert chatgpt.pause_ms(due_ms: 3_000_000, now_ms: 9_000_000) == 0
}

fn answered(callback: Int, query: String) -> Int {
  let assert Ok(#(status, _, _)) =
    ffi.http_request(
      ffi.HttpGet,
      url: "http://127.0.0.1:"
        <> int.to_string(callback)
        <> "/auth/callback?"
        <> query,
      headers: [],
      timeout_ms: 5000,
    )
  status
}

pub fn a_callback_with_another_state_does_not_end_the_sign_in_test() -> Nil {
  let directory = fresh("forged")
  let assert Ok(kept) = files.load(directory)
  let browse = fn(address) {
    assert answered(14_599, "error=access_denied&state=forged") == 404
    let state = field(address_fields(address), "state")
    assert answered(14_599, "error=access_denied&state=" <> state) == 200
    Nil
  }
  assert chatgpt.sign_in(provider(1, 14_599), directory, kept, browse)
    == Error(chatgpt.Refused(grant.Denied("access_denied")))
}

pub fn a_taken_port_is_reported_test() -> Nil {
  let directory = fresh("taken")
  let assert Ok(kept) = files.load(directory)
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(_) {
      response.new(200) |> response.set_body(mist.Bytes(bytes_tree.new()))
    })
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(taken) = process.receive(port, within: 5000)
  assert chatgpt.sign_in(provider(1, taken), directory, kept, fn(_) { Nil })
    == Error(chatgpt.PortTaken(taken))
}

pub fn a_new_refresh_token_is_kept_when_its_answer_is_refused_test() -> Nil {
  let directory = fresh("rotated")
  let kept = grant.Kept("urn:uuid:h", "oaiapp_1", "s", "e", "i", "refresh-1")
  let assert Ok(Nil) = files.save(directory, kept)
  let #(port, _) =
    script(
      [
        fn(_) {
          Answer(
            200,
            token_answer("access-2", "refresh-2", ",\"scope\":\"openid\""),
          )
        },
        fn(_) { Answer(200, "{\"refresh_token\":\"refresh-3\"}") },
      ],
      "",
    )
  let provider = provider(port, 14_600)
  assert chatgpt.renew(provider, directory)
    == Error(chatgpt.Refused(grant.NoPlanScope))
  let assert Ok(kept) = files.load(directory)
  assert kept.refresh_token == "refresh-2"
  assert chatgpt.renew(provider, directory)
    == Error(chatgpt.Refused(grant.Untrusted("token_answer")))
  let assert Ok(kept) = files.load(directory)
  assert kept.refresh_token == "refresh-3"
}

fn permissions(path: String) -> Int {
  let assert Ok(info) = simplifile.file_info(path)
  simplifile.file_info_permissions_octal(info)
}

pub fn a_directory_of_the_person_keeps_its_permissions_test() -> Nil {
  let directory = fresh("theirs")
  let assert Ok(Nil) = simplifile.create_directory_all(directory)
  let assert Ok(Nil) = simplifile.set_permissions_octal(directory, 0o755)
  let assert Ok(Nil) = files.serve(directory, "access")
  let kept = grant.Kept("h", "", "", "", "", "")
  let assert Ok(Nil) = files.save(directory, kept)
  assert permissions(directory) == 0o755
  assert permissions(directory <> "/serve") == 0o700
  assert permissions(files.record_file(directory)) == 0o600
}
