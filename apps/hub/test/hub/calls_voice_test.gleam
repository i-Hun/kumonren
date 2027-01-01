import exception
import ffi
import ffi_worker
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleeunit/should
import hub/context.{Context}
import hub/mattermost/calls/api
import hub/mattermost/calls/exchange
import hub/mattermost/calls/manager
import hub/mattermost/calls/policy
import hub/mattermost/calls/room
import hub/mattermost/calls/stop
import hub/mattermost/calls/transport
import hub/mattermost/recipient
import hub/mattermost/settings
import hub/mattermost/shared_intake
import hub/mattermost_support
import hub/send_support
import hub/session_api
import hub/support
import hub/web_providers
import mattermost
import mattermost_rooms as rooms
import mcp_hub
import model_providers
import people
import pog
import sessions

pub fn only_a_linked_live_human_can_start_test() -> Nil {
  let roster = [
    policy.Participant("alice-session", "alice", True),
    policy.Participant("bob-session", "bob", True),
    policy.Participant("bot-session", "bot", False),
  ]
  policy.can_start(True, True, "alice", roster) |> should.be_true
  policy.can_start(True, True, "stranger", roster) |> should.be_false
  policy.can_start(True, True, "bot", roster) |> should.be_false
  policy.can_start(False, True, "alice", roster) |> should.be_false
  policy.can_start(True, False, "alice", roster) |> should.be_false
  policy.has_human([policy.Participant("bot-session", "bot", False)])
  |> should.be_false
}

pub fn each_track_resolves_only_its_server_session_test() -> Nil {
  let roster = [
    policy.Participant("alice-session", "alice", True),
    policy.Participant("bob-session", "bob", True),
    policy.Participant("bot-session", "bot", False),
  ]
  policy.human_of(roster, "alice-session") |> should.equal(Ok("alice"))
  policy.human_of(roster, "bob-session") |> should.equal(Ok("bob"))
  policy.human_of(roster, "foreign-session") |> should.be_error
  policy.human_of(roster, "bot-session") |> should.equal(Error(policy.NotHuman))
}

pub fn exact_completed_turn_is_the_only_spoken_outcome_test() -> Nil {
  let entries = [
    sessions.Entry(
      1,
      "approve ABC",
      Some(sessions.Turn(
        "first",
        sessions.Done("{\"text\":\"first answer\"}", "private"),
      )),
      None,
      False,
      False,
      copied: None,
      copied_attachment: False,
      answer_at: None,
    ),
    sessions.Entry(
      2,
      "another question",
      Some(sessions.Turn(
        "other",
        sessions.Done("{\"text\":\"other answer\"}", ""),
      )),
      None,
      False,
      False,
      copied: None,
      copied_attachment: False,
      answer_at: None,
    ),
    sessions.Entry(
      3,
      "stop",
      Some(sessions.Turn("waiting", sessions.Waiting)),
      None,
      False,
      False,
      copied: None,
      copied_attachment: False,
      answer_at: None,
    ),
  ]
  let checked = fn(_, text) { Some(text) }
  policy.answer_of(entries, 1, checked)
  |> should.equal(policy.Answered("first", "first answer"))
  policy.answer_of(entries, 3, checked) |> should.equal(policy.Pending)
  policy.answer_of(entries, 4, checked) |> should.equal(policy.Silent)
  policy.utterance(" approve ABC ") |> should.equal(Ok("approve ABC"))
  policy.utterance(" stop ") |> should.equal(Ok("stop"))
  policy.utterance(" join call ") |> should.equal(Ok("join call"))
}

pub fn a_worker_cannot_submit_an_identity_or_malformed_audio_test() -> Nil {
  let session = "aaaaaaaaaaaaaaaaaaaaaaaaaa"
  let forged = <<"A":utf8, session:utf8, "user=administrator":utf8>>
  transport.decode(ffi_worker.Data(forged)) |> should.equal(transport.Invalid)
  transport.decode(ffi_worker.Data(<<"Rabc":utf8>>))
  |> should.equal(transport.Invalid)
  transport.decode(ffi_worker.Data(<<"R":utf8, session:utf8>>))
  |> should.equal(transport.Ready(session))
  transport.decode(ffi_worker.Exited) |> should.equal(transport.Closed)
}

pub fn the_port_reports_worker_loss_and_delivers_only_framed_messages_test() -> Nil {
  let assert Ok(port) = ffi_worker.open("/bin/cat")
  let selector =
    process.new_selector() |> ffi_worker.listen(port, transport.decode)
  let session = "aaaaaaaaaaaaaaaaaaaaaaaaaa"
  let assert Ok(Nil) = ffi_worker.send(port, <<"R":utf8, session:utf8>>)
  process.selector_receive(selector, 1000)
  |> should.equal(Ok(transport.Ready(session)))

  let assert Ok(failed) = ffi_worker.open("/bin/false")
  let exit =
    process.new_selector() |> ffi_worker.listen(failed, transport.decode)
  process.selector_receive(exit, 1000) |> should.equal(Ok(transport.Closed))
  ffi_worker.running(failed) |> should.be_false
}

const connection = "aaaaaaaaaaaaaaaaaaaaaaaaaa"

pub fn timely_ready_does_not_wait_for_a_denied_stop_test() -> Nil {
  list.each(
    [Ok(human_roster("someone-else")), Error(exchange.Refused)],
    fn(roster) { checked_across_ready(roster, Ok(None)) },
  )
}

pub fn authorized_stop_survives_the_ready_handover_test() -> Nil {
  checked_across_ready(Ok(human_roster("other")), Error(exchange.Refused))
}

fn checked_across_ready(
  roster: Result(api.Roster, exchange.Refused),
  expected: Result(Option(room.Event), exchange.Refused),
) -> Nil {
  let listening = process.new_subject()
  let checking = process.new_subject()
  let joined = process.new_subject()
  let after_ready = process.new_subject()
  let joiner =
    process.spawn_unlinked(fn() {
      use #(selector, events, checker) <- startup(fn() {
        let release = process.new_subject()
        process.send(checking, release)
        let _ = process.receive(release, 2500)
        roster
      })
      let ready = ffi.monotonic_ms() + 2000
      process.send(listening, events)
      let admission = room.await_ready(selector, checker, ready)
      process.send(joined, result.map(admission, fn(joined) { joined.0 }))
      let after = {
        use #(_, checker) <- result.try(admission)
        use #(event, _) <- result.map(room.receive_event(
          selector,
          checker,
          ffi.monotonic_ms() + 500,
        ))
        event
      }
      process.send(after_ready, after)
    })
  use <- exception.defer(fn() { process.kill(joiner) })
  let assert Ok(events) = process.receive(listening, 1000)
  process.send(events, room.Written(room.Stop("other")))
  let assert Ok(release) = process.receive(checking, 1000)
  process.send(events, room.RoomEvent(room.Worker(transport.Ready(connection))))
  assert process.receive(joined, 1000) == Ok(Ok(connection))
  process.send(release, Nil)
  assert process.receive(after_ready, 1000) == Ok(expected)
}

pub fn requester_and_current_human_can_stop_before_ready_test() -> Nil {
  let reads = process.new_subject()
  list.each(["requester", "other"], fn(user) {
    use #(selector, events, checker) <- startup(fn() {
      process.send(reads, Nil)
      Ok(human_roster("other"))
    })
    process.send(events, room.Written(room.Stop(user)))
    let deadline = ffi.monotonic_ms() + 1500
    assert room.await_ready(selector, checker, deadline)
      == Error(exchange.Refused)
    assert ffi.monotonic_ms() < deadline
    let checked = case user {
      "requester" -> Error(Nil)
      _ -> Ok(Nil)
    }
    assert process.receive(reads, 0) == checked
  })
}

pub fn pending_stop_lookup_does_not_extend_the_no_ready_timeout_test() -> Nil {
  let checking = process.new_subject()
  use #(selector, events, checker) <- startup(fn() {
    process.send(checking, Nil)
    process.sleep(1500)
    Error(exchange.Refused)
  })
  process.send(events, room.Written(room.Stop("other")))
  let deadline = ffi.monotonic_ms() + 100
  assert room.await_ready(selector, checker, deadline)
    == Error(exchange.Refused)
  assert process.receive(checking, 0) == Ok(Nil)
  assert ffi.monotonic_ms() < deadline + 500
}

pub fn expired_ready_cannot_start_the_room_test() -> Nil {
  use #(selector, events, checker) <- startup(fn() { Error(exchange.Refused) })
  process.send(events, room.RoomEvent(room.Worker(transport.Ready(connection))))
  assert room.await_ready(selector, checker, ffi.monotonic_ms() - 1)
    == Error(exchange.Refused)
}

pub fn bad_worker_or_owner_loss_refuses_startup_test() -> Nil {
  list.each(
    [
      room.Worker(transport.Invalid),
      room.Worker(transport.Closed),
      room.OwnerEnded,
    ],
    fn(event) {
      use #(selector, events, checker) <- startup(fn() {
        Error(exchange.Refused)
      })
      process.send(events, room.RoomEvent(event))
      process.send(
        events,
        room.RoomEvent(room.Worker(transport.Ready(connection))),
      )
      assert room.await_ready(selector, checker, ffi.monotonic_ms() + 1000)
        == Error(exchange.Refused)
    },
  )
}

fn human_roster(user: String) -> api.Roster {
  api.Roster("call", 1, [policy.Participant("session", user, True)], [])
}

fn startup(
  snapshot: fn() -> Result(api.Roster, exchange.Refused),
  run: fn(
    #(
      process.Selector(room.Incoming),
      process.Subject(room.Incoming),
      stop.Checker,
    ),
  ) -> Nil,
) -> Nil {
  let assert Ok(checker) = stop.start("requester", snapshot)
  use <- exception.defer(fn() { stop.close(checker) })
  let events = process.new_subject()
  let selector =
    process.new_selector()
    |> process.select(events)
    |> stop.listen(checker, room.StopChecked)
  run(#(selector, events, checker))
}

pub fn unconfigured_voice_leaves_both_commands_to_written_intake_test() -> Nil {
  let bot =
    context.Mattermost(
      mattermost.postgres(
        pog.named_connection(process.new_name("unused")),
        mattermost.on_mattermost,
      ),
      mattermost.http("http://127.0.0.1:1", ""),
    )
  let person = recipient.Recipient("person", people.English)
  list.each(["join call", "stop call"], fn(words) {
    let mention =
      shared_intake.Mention(
        "room",
        "root",
        "address",
        "id",
        "user",
        1,
        words,
        fn() { Ok(True) },
        fn() { Ok([]) },
        fn(_) { Ok(words) },
      )
    assert manager.accept(None, bot, mention, person) == None
    let configured = process.new_subject()
    let assert Some(run) =
      manager.accept(Some(configured), bot, mention, person)
    run()
    let assert Ok(manager.Written(_, _, _, command)) =
      process.receive(configured, 0)
    assert manager.command(words) == Some(command)
  })
}

pub fn voice_worker_requires_local_configuration_test() -> Nil {
  let bot =
    Some(settings.Mattermost("https://mattermost.example", "credential", None))
  manager.configured(fn(_) { None }, bot) |> should.equal(None)
  manager.configured(fn(_) { Some("remote-or-relative") }, bot)
  |> should.equal(None)
  manager.configured(fn(_) { Some("/usr/local/bin/worker") }, None)
  |> should.equal(None)
  manager.command("join call then approve") |> should.equal(None)
  manager.command("stop call") |> should.equal(Some(manager.Stop))
}

pub fn two_speakers_get_separate_shared_turns_and_only_their_exact_answer_test() -> Nil {
  use hub <- mattermost_support.hub
  let context = hub.context
  support.drain(context)
  let alice = mattermost_support.linked(hub)
  let bob = mattermost_support.linked(hub)
  let room = support.fresh("call-channel")
  let root = "call-" <> support.fresh("live")
  let assert Ok(Nil) = rooms.set_sharing(hub.database, True)
  let assert Ok(Nil) =
    rooms.see(hub.database, mattermost.on_mattermost, [
      rooms.Listed(room, room, False),
    ])
  let assert Ok(True) = rooms.allow(hub.database, room, None)
  let call =
    exchange.Call(
      api.Server("https://mattermost.example", ""),
      room,
      "bot",
      "call",
      alice.account,
      root,
    )
  let speaker_one = exchange.Speaker("alice-session", alice.account, alice.id)
  let speaker_two = exchange.Speaker("bob-session", bob.account, bob.id)
  let #(waiting, code) = waiting_for_approval(hub, alice)
  let words = "approve " <> code
  let second = support.fresh("stop-")
  let assert Error(exchange.Refused) =
    exchange.queue(context, call, speaker_one, words, fn() { False })
  let assert Ok(one) =
    exchange.queue(context, call, speaker_one, words, fn() { True })
  let assert Ok(two) =
    exchange.queue(context, call, speaker_two, "stop " <> second, fn() { True })
  assert one.session != two.session
  let written =
    session_api.accept(
      context,
      one.session,
      alice.id,
      support.fresh("private"),
      "private text",
      None,
      None,
      None,
    )
  assert written.status == 409
  let assert Ok([first]) =
    sessions.read_session(context.turns, session_id: one.session)
  let assert Ok([second_entry]) =
    sessions.read_session(context.turns, session_id: two.session)
  assert string.ends_with(first.text, words)
  assert string.ends_with(second_entry.text, "stop " <> second)

  let turn_one = mattermost_support.claim(hub, first.text)
  let turn_two = mattermost_support.claim(hub, second_entry.text)
  exchange.outcome(context, one) |> should.equal(policy.Pending)
  let assert Ok(_) =
    sessions.complete_turn(
      context.turns,
      turn_id: turn_two.id,
      claim_number: 1,
      answer: "{\"text\":\"second answer\"}",
      private_draft: "private",
    )
  exchange.outcome(context, two)
  |> should.equal(policy.Answered(turn_two.id, "second answer"))
  exchange.outcome(context, one) |> should.equal(policy.Pending)

  exchange.cancel(context, one)
  let assert Ok(state) =
    sessions.read_turn(context.database, turn_id: turn_one.id)
  assert state == sessions.Stopping || state == sessions.Stopped

  // The same words can authorize the action only through the written route.
  let _ = mattermost_support.open_card(hub, waiting.id)
  mattermost_support.pass(hub, alice, [mattermost_support.post(alice, words)])
  assert mattermost_support.said(hub, alice) == ["Approved."]
}

fn waiting_for_approval(
  hub: mattermost_support.Hub,
  person: mattermost_support.Person,
) -> #(support.Turn, String) {
  let text = support.fresh("request-approval")
  mattermost_support.pass(hub, person, [mattermost_support.post(person, text)])
  let turn = mattermost_support.claim(hub, text)
  let assert #(200, _) =
    send_support.send(hub.context, turn, "c1", send_support.arguments)
  let assert #(200, _) = send_support.wait(hub.context, turn)
  mattermost_support.pass(hub, person, [])
  let assert [card] = mattermost_support.said(hub, person)
  let assert Ok(#(_, rest)) = string.split_once(card, "`approve ")
  let assert Ok(#(code, _)) = string.split_once(rest, "`")
  #(turn, code)
}

/// A call keeps the context that it began with.
pub fn a_call_sees_a_provider_that_was_added_after_it_began_test() -> Nil {
  use hub <- mattermost_support.hub
  let context = hub.context
  support.drain(context)
  let alice = mattermost_support.linked(hub)
  let room = support.fresh("call-channel")
  let assert Ok(Nil) = rooms.set_sharing(hub.database, True)
  let assert Ok(Nil) =
    rooms.see(hub.database, mattermost.on_mattermost, [
      rooms.Listed(room, room, False),
    ])
  let assert Ok(True) = rooms.allow(hub.database, room, None)
  let call =
    exchange.Call(
      api.Server("https://mattermost.example", ""),
      room,
      "bot",
      "call",
      alice.account,
      "call-" <> support.fresh("late"),
    )
  let speaker = exchange.Speaker("alice-session", alice.account, alice.id)
  let settings =
    model_providers.settings(
      model_providers.openai,
      "http://models.invalid/v1",
      "",
      "",
      model_providers.key,
    )
  let model =
    model_providers.model("late", [
      #("context_tokens", "128000"),
      #("max_output_tokens", "4096"),
      #("input_price", "1"),
      #("output_price", "1"),
    ])
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  let assert Ok(added) =
    web_providers.seal(
      vault,
      model_providers.stored("late", settings, <<>>, [model], 1),
      "sk-late",
    )
  // As the context from before the provider was added would answer.
  let began =
    Context(
      ..context,
      review_vault: Some(vault),
      kept_providers: fn() { Ok([added]) },
      accept_with_choice: fn(_, _, _, _, _) { Error(sessions.OtherModel) },
    )
  let assert Ok(_) =
    exchange.queue(began, call, speaker, "hello", fn() { True })
  Nil
}
