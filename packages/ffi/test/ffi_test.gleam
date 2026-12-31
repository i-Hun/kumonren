import ffi
import ffi/aes
import ffi/application
import ffi/ed25519
import ffi/memory
import ffi/oidc_options
import ffi/tls_peer
import gleam/bit_array
import gleam/dynamic
import gleam/erlang/atom
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/result
import gleeunit

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn no_server_is_a_typed_failure_test() -> Nil {
  let certificates = ffi.Certificates("no-ca", "no-certificate", "no-key")
  let assert Ok(channel) =
    ffi.open_grpc("nobody", host: "127.0.0.1", port: 1, certificates:)
  let answer =
    ffi.call_grpc(
      channel,
      path: "/a.B/C",
      message: <<>>,
      timeout_ms: 2000,
      from: Nil,
      with: fn(_, _) { Nil },
    )
  let assert Error(ffi.Unreachable(_)) = answer
  Nil
}

pub fn a_name_becomes_an_address_or_a_typed_failure_test() -> Nil {
  assert ffi.ipv4("127.0.0.1") == Ok("127.0.0.1")
  assert ffi.ipv4("localhost") == Ok("127.0.0.1")
  let assert Error(_) = ffi.ipv4("nobody.invalid")
  Nil
}

pub fn a_stream_without_a_server_is_a_typed_failure_test() -> Nil {
  let answer =
    ffi.http_post_stream(
      url: "http://127.0.0.1:1/",
      headers: [],
      content_type: "application/json",
      body: <<>>,
      timeout_ms: 2000,
      from: Nil,
      with: fn(_, _, _) { Nil },
    )
  assert answer == Error(ffi.HttpUnreachable)
  // The client wrote nothing to the mailbox of the caller.
  let mailbox = process.new_selector() |> process.select_other(fn(_) { Nil })
  assert process.selector_receive(mailbox, 50) == Error(Nil)
}

/// The second example of RFC 8032, section 7.1.
pub fn ed25519_signs_as_the_standard_says_test() -> Nil {
  let assert Ok(private) =
    bit_array.base16_decode(
      "4CCD089B28FF96DA9DB6C346EC114E0F5B8A319F35ABA624DA8CF6ED4FB8A6FB",
    )
  let assert Ok(public) = ffi.ed25519_public_key(private)
  assert bit_array.base16_encode(public)
    == "3D4017C3E843895A92B70AA74D1B7EBC9C982CCF2EC4968CC0CD55F12AF4660C"
  let assert Ok(signature) = ffi.ed25519_sign(<<0x72>>, private)
  assert bit_array.base16_encode(signature)
    == "92A009A9F0D4CAB8720E820B5F642540A2B27B5416503F8FB3762223EBDB69DA085AC1E43E15996E458F3613D0F11D8C387B2EAEB4302AEEB00D291612BB0C00"
  assert ffi.ed25519_verify(<<0x72>>, signature, public)
  assert !ffi.ed25519_verify(<<0x73>>, signature, public)
  assert !ffi.ed25519_verify(<<0x72>>, <<>>, public)
  assert !ffi.ed25519_verify(<<0x72>>, signature, <<>>)
  assert ffi.ed25519_public_key(<<1>>) == Error(ed25519.WrongKeySize(1))
  assert ffi.ed25519_sign(<<>>, <<1>>) == Error(ed25519.WrongKeySize(1))
}

pub fn a_sealed_text_opens_with_its_own_key_only_test() -> Nil {
  let key = <<1:256>>
  let assert Ok(sealed) = ffi.aes_seal(<<"text":utf8>>, key, <<"row":utf8>>)
  assert ffi.aes_open(sealed, key, <<"row":utf8>>) == Ok(<<"text":utf8>>)
  assert ffi.aes_open(sealed, <<2:256>>, <<"row":utf8>>)
    == Error(aes.NotAuthentic)
  assert ffi.aes_open(sealed, key, <<"other row":utf8>>)
    == Error(aes.NotAuthentic)
  assert ffi.aes_open(<<sealed:bits, 0>>, key, <<"row":utf8>>)
    == Error(aes.NotAuthentic)
  assert ffi.aes_open(<<1, 2, 3>>, key, <<"row":utf8>>)
    == Error(aes.TooShort(3))
  assert ffi.aes_seal(<<"text":utf8>>, <<1:128>>, <<>>)
    == Error(aes.WrongKeySize(16))
  // The same text never looks the same.
  assert ffi.aes_seal(<<"text":utf8>>, key, <<"row":utf8>>) != Ok(sealed)
}

pub fn no_provider_is_a_typed_failure_test() -> Nil {
  let assert Ok(_) =
    ffi.oidc_start("nobody_there", "https://127.0.0.1:1", 1000, 0)
  let client =
    ffi.oidc_client(
      "nobody_there",
      "client",
      "secret",
      "https://hub.example/auth/callback",
      "https://127.0.0.1:1",
      1000,
      fn(code) { "refused " <> code },
      fn(detail) { "untrusted " <> detail },
      fn(detail) { "unanswered " <> detail },
    )
  let ready = "unanswered provider_not_ready"
  assert ffi.oidc_sign_in_url(client, ["openid"], "s", "n", "v", [])
    == Error(ready)
  assert ffi.oidc_scopes_supported(client) == Error(ready)
  let assert Error("unanswered " <> _) =
    ffi.oidc_exchange(client, "code", "n", "v")
  let assert Error("unanswered " <> _) =
    ffi.oidc_refresh(client, "token", "subject")
  Nil
}

/// What a process holds that waits with a large value.
fn held_with(value: List(Int)) -> Int {
  let ready = process.new_subject()
  let pid =
    process.spawn_unlinked(fn() {
      process.send(ready, Nil)
      let end = process.new_subject()
      let assert Ok(Nil) = process.receive(end, within: 60_000)
      assert value != []
    })
  let assert Ok(Nil) = process.receive(ready, within: 1000)
  let assert Ok(bytes) = ffi.memory_of(pid)
  process.kill(pid)
  bytes
}

pub fn a_shared_value_is_not_copied_test() -> Nil {
  let value = list.repeat(1, 10_000)
  let shared = ffi.share(value)
  assert held_with(value) > 100_000
  assert held_with(shared) < 10_000
  assert shared == value
}

pub fn an_ended_process_holds_nothing_test() -> Nil {
  let ended = process.new_subject()
  let pid = process.spawn(fn() { process.send(ended, Nil) })
  let monitor = process.monitor(pid)
  let assert Ok(Nil) = process.receive(ended, within: 1000)
  let assert Ok(_) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(_) { Nil })
    |> process.selector_receive(1000)
  assert ffi.memory_of(pid) == Error(memory.ProcessEnded)
}

pub fn garbage_is_given_back_test() -> Nil {
  let answers = process.new_subject()
  process.spawn(fn() {
    let own = fn() {
      let assert Ok(bytes) = ffi.memory_of(process.self())
      bytes
    }
    assert list.length(list.repeat(1, 100_000)) == 100_000
    let before = own()
    ffi.collect_garbage()
    process.send(answers, #(before, own()))
  })
  let assert Ok(#(before, after)) = process.receive(answers, within: 5000)
  assert before > 100_000
  assert after < 10_000
}

pub fn a_connect_that_gets_no_answer_is_not_a_connection_test() -> Nil {
  let assert Ok(Nil) = application.start(["ssl"])
  // Nobody accepts, so the queue of the port is soon full and drops the rest.
  let assert Ok(server) =
    tls_peer.listen(0, [#(atom.create("backlog"), dynamic.int(0))])
  let assert Ok(#(_, port)) = tls_peer.sockname(server)
  let post = fn() {
    ffi.http_post(
      url: "http://127.0.0.1:" <> int.to_string(port) <> "/",
      headers: [],
      content_type: "application/json",
      body: <<>>,
      timeout_ms: 1500,
    )
  }
  let _ = post()
  let _ = post()
  assert post() == Error(ffi.HttpUnreachable)
}

/// The settings of a provider name where its keys and tokens are.
pub fn an_issuer_with_https_may_not_name_an_address_without_test() -> Nil {
  let assert Ok(_) = application.start(["inets"])
  let send = fn(issuer, address) {
    let target = dynamic.array([dynamic.string(address), dynamic.list([])])
    let get = atom.create("get")
    oidc_options.request(
      get,
      target,
      [],
      dynamic.list([]),
      oidc_options.transport(issuer),
    )
  }
  let refused = Error(atom.to_dynamic(atom.create("insecure_endpoint")))
  assert send("https://idp.example.com", "http://127.0.0.1:1/keys") == refused
  assert send("HTTPS://idp.example.com", "http://127.0.0.1:1/token") == refused
  // Nobody answers there, which only a request that was sent can find out.
  let unanswered = send("http://idp.example.com", "http://127.0.0.1:1/keys")
  assert unanswered != refused && result.is_error(unanswered)
}

pub fn an_https_issuer_sends_no_browser_to_an_address_without_test() -> Nil {
  let to = fn(issuer, address) {
    oidc_options.browser_address(issuer, <<address:utf8>>, fn(why) { why })
  }
  let secure = "https://idp.example.com/authorize"
  let plain = "http://idp.example.com/authorize"
  assert to("https://idp.example.com", secure) == Ok(secure)
  assert to("https://idp.example.com", plain) == Error("insecure_endpoint")
  assert to("http://idp.example.com", plain) == Ok(plain)
}
