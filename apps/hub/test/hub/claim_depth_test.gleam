//// Lower the person's limit while a real nested executor claim is assembled.

import delegation
import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/string
import hub/api_session_support as browser
import hub/clock
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/send_support
import hub/support
import identity
import sessions
import wisp/simulate

const settings = "/api/v1/autonomy/delegation"

fn set_depth(context: Context, user: browser.Browser, depth: Int) -> Nil {
  assert browser.ask(user, http.Put, settings)
    |> browser.with_key(user.form_key)
    |> simulate.json_body(json.object([#("max_depth", json.int(depth))]))
    |> support.send(context, _)
    == #(204, "")
  Nil
}

fn start(
  context: Context,
  turn: support.Turn,
  work: delegation.Work,
) -> String {
  let arguments =
    split.arguments([work], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let content =
    split.named(context, turn, "background", arguments) |> send_support.content
  let assert Ok([attempt]) =
    json.parse(
      content,
      decode.at(
        ["parts"],
        decode.list(decode.at(
          [
            "attempt",
          ],
          decode.string,
        )),
      ),
    )
  attempt
}

pub fn lowering_depth_during_a_fresh_nested_claim_refuses_the_grant_test() -> Nil {
  lower_during_claim(replay: False)
}

pub fn lowering_depth_during_a_nested_claim_replay_refuses_the_grant_test() -> Nil {
  lower_during_claim(replay: True)
}

fn lower_during_claim(replay replay: Bool) -> Nil {
  use world <- split.with_board
  let context = world.context
  let user = browser.sign_in(context)
  set_depth(context, user, 2)
  let root = split.lead(world).turn
  let middle = split.part(support.fresh("Parent"), "")
  let _ = start(context, root, middle)
  let #(parent, _) = split.take(context, middle.title)
  let child = split.part(support.fresh("Nested"), "")
  let id = start(context, parent, child)
  let key = support.fresh("claim")
  case replay {
    False -> Nil
    True -> {
      let assert #(200, body) = support.claim(context, key)
      assert support.text_of(body, "turn_id") == id
    }
  }
  // The signing clock runs after the initial depth check. A successful PUT
  // commits the new setting before the claim can finish assembling its grant.
  let during =
    identity.clock(fn() {
      set_depth(context, user, 1)
      clock.unix_seconds()
    })
  let response = support.claim(Context(..context, clock: during), key)
  assert support.send(context, browser.ask(user, http.Get, settings))
    == #(200, "{\"max_depth\":1}")
  assert response == #(204, "")
  assert sessions.read_turn(world.database, id)
    == Ok(sessions.Failed("delegation_depth"))
  assert support.claim(context, key) == #(409, "{\"error\":\"turn_finished\"}")
}
