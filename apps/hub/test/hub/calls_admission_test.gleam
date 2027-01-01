import exception
import gleam/bytes_tree
import gleam/erlang/process
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{Context}
import hub/mattermost/calls/api
import hub/mattermost/calls/manager
import hub/mattermost/recipient
import hub/mattermost/shared_intake
import hub/mattermost_support
import hub/media
import hub/support
import mattermost
import mattermost_rooms as rooms
import mist
import model_media
import models
import people

const call_start = 9_000_000_000_000

const bot_id = "bot12345678901234567890123"

pub fn a_pre_call_mention_cannot_take_the_place_of_an_in_call_join_test() -> Nil {
  use hub <- mattermost_support.hub
  let user = mm_id()
  let caller = company_people.someone(hub.database, "Calls requester")
  mattermost_support.link(hub, user, caller.id)
  let assert Ok(Nil) = rooms.set_sharing(hub.database, True)
  let assert Ok(transcriber) =
    models.transcriber("stt", "test", 1, fn(_) { Ok("words") })
  let assert Ok(speaker) =
    model_media.speaker("tts", "test", 1, fn(_) { Ok(<<"sound":utf8>>) })
  let context =
    Context(
      ..hub.context,
      media: media.Media(
        ..hub.context.media,
        transcriber: Some(transcriber),
        speaker: Some(speaker),
      ),
    )
  let chat =
    mattermost_support.with_mattermost(hub, [], [], fn(channel, text) {
      process.send(hub.sent, mattermost_support.Sent(channel, text))
      Ok(Nil)
    })
  let assert [bot] = chat.chats
  let stamp = ",\"start_at\":" <> int.to_string(call_start)
  list.each([#(call_start, True), #(call_start + 1, False)], fn(example) {
    let #(written, earlier) = example
    let room = mm_id()
    let assert Ok(Nil) =
      rooms.see(hub.database, mattermost.on_mattermost, [
        rooms.Listed(room, room, False),
      ])
    let assert Ok(True) = rooms.allow(hub.database, room, None)
    use server <- serve_call(room, user, stamp)
    let assert Ok(running) =
      manager.start(context, manager.Config("/bin/false", server))
    use <- exception.defer(fn() {
      process.send(running.data, manager.ParentEnded)
    })
    let post = fn(id, at) {
      let mention =
        shared_intake.Mention(
          room,
          id,
          id,
          id,
          user,
          at,
          "join call",
          fn() { Ok(True) },
          fn() { Ok([]) },
          fn(_) { Ok("join call") },
        )
      let person = recipient.Recipient(caller.id, people.English)
      let assert Some(accept) =
        manager.accept(Some(running.data), bot, mention, person)
      accept()
    }
    case earlier {
      True -> post("older", call_start - 1)
      False -> Nil
    }
    post("in-call", written)
    case earlier {
      True -> {
        assert process.receive(hub.sent, 3000)
          == Ok(mattermost_support.Sent(
            "older",
            "I could not join the active call.",
          ))
      }
      False -> Nil
    }
    let assert Ok(mattermost_support.Sent(channel, notice)) =
      process.receive(hub.sent, 3000)
    assert channel == room
    assert string.starts_with(notice, "Kumonren is about to join this call.")
    // The admitted request posts a disclosure even though the test worker exits.
    let assert Ok(mattermost_support.Sent("in-call", _)) =
      process.receive(hub.sent, 3000)
    Nil
  })
}

pub fn call_roster_requires_a_positive_integer_start_time_test() -> Nil {
  let room = mm_id()
  let user = mm_id()
  serve_call(
    room,
    user,
    ",\"start_at\":" <> int.to_string(call_start),
    fn(server) {
      let assert Ok(_) = api.roster(server, room, bot_id)
      Nil
    },
  )
  list.each(["", "0", "-1", "null", "1.5", "\"123\""], fn(raw) {
    let field = case raw {
      "" -> ""
      _ -> ",\"start_at\":" <> raw
    }
    serve_call(room, user, field, fn(server) {
      assert api.roster(server, room, bot_id) == Error(api.Unavailable)
    })
  })
}

fn mm_id() -> String {
  support.fresh("voice")
  |> string.replace("-", "")
  |> string.pad_start(26, "0")
}

fn serve_call(
  room: String,
  user: String,
  timestamp_field: String,
  run: fn(api.Server) -> Nil,
) -> Nil {
  let members =
    "[{\"user_id\":\"" <> bot_id <> "\"},{\"user_id\":\"" <> user <> "\"}]"
  let accounts =
    "[{\"id\":\""
    <> bot_id
    <> "\",\"is_bot\":true,\"delete_at\":0},{\"id\":\""
    <> user
    <> "\",\"delete_at\":0}]"
  let call =
    "{\"channel_id\":\""
    <> room
    <> "\",\"call\":{\"id\":\""
    <> room
    <> "\""
    <> timestamp_field
    <> ",\"sessions\":[{\"session_id\":\""
    <> user
    <> "\",\"user_id\":\""
    <> user
    <> "\"}]}}"
  let roster_path = "/plugins/com.mattermost.calls/" <> room
  let members_path = "/api/v4/channels/" <> room <> "/members/ids"
  let port = process.new_subject()
  let assert Ok(server) =
    mist.new(fn(request) {
      let #(status, body) = case request.path {
        "/api/v4/users/me" -> #(
          200,
          "{\"id\":\"" <> bot_id <> "\",\"is_bot\":true}",
        )
        path if path == roster_path -> #(200, call)
        path if path == members_path -> #(200, members)
        "/api/v4/users/ids" -> #(200, accounts)
        _ -> #(404, "")
      }
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.start
  use <- exception.defer(fn() {
    process.unlink(server.pid)
    process.send_abnormal_exit(server.pid, "done")
  })
  let assert Ok(at) = process.receive(port, 5000)
  run(api.Server("http://127.0.0.1:" <> int.to_string(at), "calls-test-token"))
}
