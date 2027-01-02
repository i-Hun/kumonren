import ffi
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import launcher/action
import launcher/hosts
import launcher/keyed_get
import launcher/operation
import launcher/operation_fixture as fixture
import launcher/protocol
import sandbox

pub fn a_refused_version_is_told_in_a_sentence_and_passed_on_test() -> Nil {
  use #(status, code, sentence) <- list.each([
    #(
      503,
      "protocol_too_new",
      Some("the hub is older than this launcher: upgrade the hub"),
    ),
    #(
      503,
      "protocol_too_old",
      Some("this launcher is older than the hub supports: upgrade it"),
    ),
    #(503, "try_again", None),
    #(409, "protocol_too_old", None),
  ])
  let log = process.new_subject()
  let body = <<"{\"error\":\"":utf8, code:utf8, "\"}":utf8>>
  let answer: Result(#(Int, BitArray), ffi.HttpFailure) = Ok(#(status, body))
  assert protocol.noticing(answer, process.send(log, _)) == answer
  assert process.receive(log, 0) |> option.from_result == sentence
}

const prefix = "https://hub.invalid/internal/v1/sandbox-operations/"

const host = "state.example.invalid"

const too_new = Ok(#(503, [], <<"{\"error\":\"protocol_too_new\"}">>))

const too_old = Ok(#(503, [], <<"{\"error\":\"protocol_too_old\"}">>))

const admitted = Ok(#(204, [], <<>>))

const target = Ok(#(200, [], <<host:utf8>>))

type Reply =
  Result(ffi.HttpReply, ffi.HttpFailure)

fn resume(
  post: operation.Post,
) -> Result(keyed_get.Outcome, operation.Failure) {
  let access =
    operation.Turn(
      "https://hub.invalid",
      "secret",
      "a-1",
      "turn",
      "token",
      post,
    )
  let book = hosts.new()
  let assert Ok(_) = hosts.start(book)
  let assert Ok(ceiling) = sandbox.hosts(host)
  use allowed, admission <- operation.run(
    access,
    action.Command,
    fn(work) { work() },
    fn(_) { Ok(sandbox.Stopped) },
  )
  use scope <- keyed_get.resume(admission, "call", allowed)
  use <- hosts.with(book, "a-1", allowed.hosts, sandbox.NotRunning, fn(_) {
    Ok(Nil)
  })
  scope(book, ceiling)
}

/// Drive the admission worker one callback at a time. Only the selected
/// preflight may repeat, with the same operation, credentials and call ID.
fn preflight(
  path: String,
  replies: List(Reply),
  expected: Result(keyed_get.Outcome, operation.Failure),
) -> Nil {
  let calls = process.new_subject()
  let result = process.new_subject()
  process.spawn(fn() {
    let post = fn(url, _, _, body, _) {
      process.call(calls, 2000, fn(reply) { #(url, body, reply) })
    }
    process.send(result, resume(post))
  })
  let answer = fn(path, response) {
    let #(url, body, reply) = fixture.take(calls)
    assert url == prefix <> path
    process.send(reply, response)
    body
  }
  case path {
    "keyed-target" -> {
      answer("admit", admitted)
      Nil
    }
    _ -> Nil
  }
  let assert [first, ..rest] = replies
  let body = answer(path, first)
  list.each(rest, fn(reply) {
    assert answer(path, reply) == body
  })
  case expected {
    Ok(_) -> {
      case path {
        "admit" -> {
          answer("keyed-target", target)
          Nil
        }
        _ -> Nil
      }
      answer("keyed-resume", Ok(#(202, [], <<>>)))
      answer("finish", admitted)
    }
    Error(operation.Unavailable) -> answer("withdraw", admitted)
    Error(operation.Driver(_)) | Error(operation.Denied) ->
      answer("finish", admitted)
  }
  assert fixture.take(result) == expected
}

pub fn admission_and_target_retry_only_version_refusals_test() -> Nil {
  use #(path, success, failure) <- list.each([
    #("admit", admitted, Error(operation.Unavailable)),
    #(
      "keyed-target",
      target,
      Error(
        operation.Driver(sandbox.Unavailable("keyed command outcome unknown")),
      ),
    ),
  ])
  preflight(path, [too_new, too_old, success], Ok(keyed_get.Pending))
  preflight(path, [too_old, too_new, too_old], failure)
  use unclear <- list.each([
    Ok(#(503, [], <<"{\"error\":\"try_again\"}">>)),
    Ok(#(503, [], <<"{\"detail\":\"protocol_too_new\"}">>)),
    Error(ffi.HttpTimeout),
  ])
  preflight(path, [unclear], failure)
  preflight(path, [too_new, unclear], failure)
}
