//// Scheduled and posted card results in a team thread, through Slack's Web API.

import gleam/http.{Post}
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{Context, Mattermost}
import hub/conversation_list_support as public
import hub/mattermost_support
import hub/slack_stand_in.{type Stand, Acknowledged, Called, Connected}
import hub/support
import hub/team_board_support as board
import hub/thread_destination_support.{type Setup, Setup} as chat
import mattermost
import mattermost_rooms as rooms
import triggers
import wisp/simulate

const root = "1.500000"

const title = "Release `notes`"

fn with_slack_thread(run: fn(Setup, Stand, String) -> Nil) -> Nil {
  use setup <- chat.with_setup
  use stand <- slack_stand_in.run
  let room = support.fresh("C")
  let api =
    mattermost.slack_at(
      setup.context.database,
      api: stand.url <> "/api",
      files: stand.url <> "/files/",
      token: slack_stand_in.bot_token,
    )
  let assert Ok(Nil) =
    rooms.see(setup.context.database, api.surface, [
      rooms.Listed(room, "ops", False),
    ])
  let store = mattermost.postgres(setup.context.database, api.surface)
  let context = Context(..setup.context, chats: [Mattermost(store:, api:)])
  let setup = Setup(..setup, context:, room:)
  run(setup, stand, chat.destination(setup, root))
}

fn post_card(setup: Setup, destination: String, answer: String) -> Nil {
  let world = setup.world
  let task = board.added(world, title, world.bo.id)
  let assert #(200, _) =
    board.act_as(world, world.bo, task, "start", board.at(0))
  let assert #(200, _) =
    board.act_as(world, world.bo, task, "finish", [
      #("result", json.string(answer)),
      ..board.at(1)
    ])
  let request =
    simulate.request(Post, "/")
    |> simulate.json_body(
      json.object([
        #("destination", json.string(destination)),
        #("files", json.array([], json.string)),
      ]),
    )
  assert public.call(
      setup.context,
      world.bo,
      Post,
      "teams/{team}/board/{task}/thread",
      [world.team, task],
      request,
    )
    == #(200, "{\"posted\":true}")
}

fn posts(setup: Setup, stand: Stand) -> List(String) {
  use event <- list.filter_map(mattermost_support.drain(stand.seen))
  case event {
    Called("/api/chat.postMessage", _, body) -> {
      assert support.text_of(body, "channel") == setup.room
      assert support.text_of(body, "thread_ts") == root
      assert string.contains(body, "\"unfurl_links\":false")
      assert string.contains(body, "\"unfurl_media\":false")
      assert !string.contains(body, "\"link_names\"")
      Ok(support.text_of(body, "text"))
    }
    Called(..) | Connected(_) | Acknowledged(_) -> Error(Nil)
  }
}

pub fn a_posted_card_has_a_title_block_and_readable_result_test() -> Nil {
  use setup, stand, destination <- with_slack_thread
  post_card(setup, destination, "See <https://example.test/|notes> & <!here>.")
  assert posts(setup, stand)
    == [
      "```\nRelease `notes`\n```\nSee &lt;https://example.test/|notes&gt; &amp; &lt;!here&gt;.",
    ]
}

pub fn a_scheduled_run_posts_only_the_title_block_and_public_prose_test() -> Nil {
  use setup, stand, destination <- with_slack_thread
  let #(id, prompt) = chat.fired(setup, destination)
  chat.answer(setup, prompt, "Two orders are late.", [])
  chat.deliver(setup.context)
  assert posts(setup, stand)
    == ["```\nMorning report\n```\nTwo orders are late."]
  assert chat.delivery_of(setup, id) == Some(triggers.Delivered)
}

// Without the answer fence this would fit, but it used to take two messages.
fn across_the_old_boundary() -> String {
  string.repeat("a", 3467) <> "\nThe tail"
}

fn legacy(title: String, answer: String) -> List(String) {
  let slack = mattermost.on_slack
  let text =
    mattermost.code_block(slack, title)
    <> "\n"
    <> mattermost.code_block(slack, answer)
  text
  |> mattermost.limit("truncated")
  |> mattermost.messages(slack, _)
}

pub fn a_run_resumes_after_a_part_sent_before_upgrade_test() -> Nil {
  use setup, stand, destination <- with_slack_thread
  let #(id, prompt) = chat.fired(setup, destination)
  let answer = across_the_old_boundary()
  chat.answer(setup, prompt, answer, [])
  let assert [first, second] = legacy("Morning report", answer)
  let assert [Mattermost(store:, api:)] = setup.context.chats
  let address = chat.address(setup, root)
  let assert Ok(pending) = mattermost.pending(store)
  let assert Ok(post) =
    list.find(pending, fn(post) { post.channel_id == address })
  // The first payload and its journal entry are what the old Hub left behind.
  assert api.send(address, first, []) == Ok(Nil)
  assert posts(setup, stand) == [first]
  assert mattermost.part_sent(store, post.post_id, 1) == Ok(Nil)
  chat.deliver(setup.context)
  assert posts(setup, stand) == [second]
  assert chat.delivery_of(setup, id) == Some(triggers.Delivered)
  chat.deliver(setup.context)
  assert posts(setup, stand) == []
}

pub fn a_posted_card_keeps_legacy_parts_and_truncation_test() -> Nil {
  use setup, stand, destination <- with_slack_thread
  let answer = across_the_old_boundary()
  let assert [first, second] = legacy(title, answer)
  post_card(setup, destination, answer)
  assert posts(setup, stand) == [first, second]
  let long = string.repeat("Line of text\n", 1300) <> "Beyond the limit"
  post_card(setup, destination, long)
  assert posts(setup, stand) == legacy(title, long)
}

pub fn a_posted_card_keeps_the_block_for_code_or_blank_results_test() -> Nil {
  use setup, stand, destination <- with_slack_thread
  list.each(["Try `this`", "```\n<@U123>\n```", "", " \t\n "], fn(answer) {
    post_card(setup, destination, answer)
    let escaped = string.replace(answer, "<@U123>", "&lt;@U123&gt;")
    assert posts(setup, stand) == legacy(title, escaped)
  })
}
