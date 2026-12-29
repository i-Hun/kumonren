//// A long result that the chat takes in several messages.

import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost_support.{Sent}
import hub/support
import mattermost
import sessions

pub fn a_long_answer_that_stops_half_way_goes_on_without_a_repeat_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  let text = support.fresh("question")
  let question = mattermost_support.post(person, text)
  mattermost_support.pass(hub, person, [question])
  let turn = mattermost_support.claim(hub, text)
  let answer =
    string.repeat("alpha alpha alpha alpha\n", 200)
    <> string.repeat("omega omega omega omega\n", 200)
  let assert Ok(_) =
    sessions.complete_turn(
      hub.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: json.to_string(json.object([#("text", json.string(answer))])),
      private_draft: "",
    )
  // Slack takes such a text in several messages. Each of those with the second
  // half is refused at first.
  let pass = fn(takes: fn(String) -> Bool) {
    let context =
      mattermost_support.with_mattermost(
        hub,
        [mattermost_support.newer(person.channel)],
        [#(person.channel.id, question)],
        fn(channel, part) {
          case takes(part) {
            True -> {
              process.send(hub.sent, Sent(channel, part))
              Ok(Nil)
            }
            False -> Error(mattermost.refused(500))
          }
        },
      )
    let assert Some(Mattermost(store:, api:)) = context.mattermost
    let api = mattermost.Api(..api, surface: mattermost.on_slack)
    poller.pass(Context(..context, mattermost: Some(Mattermost(store:, api:))))
    mattermost_support.said(hub, person)
  }
  let first = pass(fn(part) { !string.contains(part, "omega") })
  assert first != []
  let second = pass(fn(_) { True })
  assert second != []
  assert !list.any(second, list.contains(first, _))
  let lines =
    list.append(first, second)
    |> list.flat_map(string.split(_, "\n"))
    |> list.filter(fn(line) { line != "```" && line != "" })
  assert list.length(lines) == 400
  assert pass(fn(_) { True }) == []
}
