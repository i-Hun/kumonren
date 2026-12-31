//// The bot on Teams, against a stand-in of Microsoft: the same rules as on
//// Mattermost, and what a call must carry to be taken.

import gleam/dict
import gleam/erlang/process
import gleam/http
import gleam/json.{type Json}
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleam/uri
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/mattermost/poller
import hub/mattermost/settings
import hub/mattermost/teams_bot
import hub/mattermost_support.{type Hub}
import hub/question_support
import hub/router
import hub/send_support
import hub/support
import hub/teams_stand_in.{
  type Key, type Stand, AskedKeys, AskedToken, Posted, Refused,
}
import mattermost
import questions
import sessions
import wisp/simulate

/// A person with their personal chat with the bot.
type Teams {
  Teams(
    hub: Hub,
    stand: Stand,
    context: Context,
    hosts: mattermost.TeamsHosts,
    bot: mattermost.TeamsBot,
    conversation: String,
    account: String,
  )
}

fn with_teams(run: fn(Teams) -> Nil) -> Nil {
  use hub <- mattermost_support.hub
  use stand <- teams_stand_in.run
  let hosts = mattermost.teams_stand_in(stand.url)
  let bot =
    mattermost.teams_bot(
      teams_stand_in.app_id,
      teams_stand_in.password,
      teams_stand_in.tenant,
    )
  let now = fn() { hub.context.clock.now() * 1000 }
  let api = mattermost.teams(hub.database, hosts:, bot:, now:)
  let context =
    Context(
      ..hub.context,
      chats: [Mattermost(mattermost.postgres(hub.database, api.surface), api)],
      teams: Some(teams_bot.intake_at(hub.database, hosts, bot)),
    )
  run(Teams(
    hub:,
    stand:,
    context:,
    hosts:,
    bot:,
    // As Teams writes them, with a `:`.
    conversation: "a:1" <> support.fresh("chat"),
    account: support.fresh("abc"),
  ))
}

/// Ids of a directory are hex digits and `-`.
fn account(teams: Teams) -> String {
  string.replace(teams.account, "abc-", "abc-0000-")
}

/// An activity as Teams sends it, with fields put in place of the usual ones.
fn activity(
  teams: Teams,
  id: String,
  text: String,
  changed: List(#(String, Json)),
) -> String {
  let usual = [
    #("type", json.string("message")),
    #("id", json.string(id)),
    #("serviceUrl", json.string(teams.stand.url)),
    #("channelId", json.string("msteams")),
    #("text", json.string(text)),
    #(
      "conversation",
      json.object([
        #("id", json.string(teams.conversation)),
        #("conversationType", json.string("personal")),
        #("tenantId", json.string(teams_stand_in.tenant)),
      ]),
    ),
    #(
      "channelData",
      json.object([
        #("tenant", json.object([#("id", json.string(teams_stand_in.tenant))])),
      ]),
    ),
    #(
      "from",
      json.object([
        #("id", json.string("29:1abc")),
        #("aadObjectId", json.string(account(teams))),
      ]),
    ),
  ]
  usual
  |> list.filter(fn(field) { list.key_find(changed, field.0) == Error(Nil) })
  |> list.append(changed)
  |> json.object
  |> json.to_string
}

fn claims(
  teams: Teams,
  changed: List(#(String, Json)),
) -> List(#(String, Json)) {
  let now = teams.context.clock.now()
  let usual = [
    #("iss", json.string(teams_stand_in.issuer)),
    #("aud", json.string(teams_stand_in.app_id)),
    #("exp", json.int(now + 3600)),
    #("nbf", json.int(now - 10)),
    #("serviceurl", json.string(teams.stand.url)),
  ]
  usual
  |> list.filter(fn(claim) { list.key_find(changed, claim.0) == Error(Nil) })
  |> list.append(changed)
}

fn signed(teams: Teams) -> String {
  teams_stand_in.token(teams_stand_in.teams_key(), "RS256", claims(teams, []))
}

/// The status of a call with this `authorization` header.
fn call(teams: Teams, authorization: String, body: String) -> Int {
  let request =
    simulate.request(http.Post, "/webhooks/teams")
    |> simulate.string_body(body)
    |> simulate.header("content-type", "application/json")
  let request = case authorization {
    "" -> request
    token -> simulate.header(request, "authorization", "Bearer " <> token)
  }
  router.handle(request, teams.context).status
}

fn write(teams: Teams, id: String, text: String) -> Nil {
  assert call(teams, signed(teams), activity(teams, id, text, [])) == 200
}

/// The bodies of what the bot posted in this chat since the last look.
fn said(teams: Teams) -> List(String) {
  let path = uri.percent_encode(teams.conversation)
  case process.receive(teams.stand.seen, 0) {
    Ok(Posted(at, body)) -> {
      assert at == path || at == teams.conversation
      [body, ..said(teams)]
    }
    Ok(Refused(method, at)) -> [method <> " " <> at, ..said(teams)]
    Ok(AskedKeys(_)) | Ok(AskedToken(..)) -> said(teams)
    Error(Nil) -> []
  }
}

fn pass(teams: Teams) -> List(String) {
  poller.pass(teams.context)
  said(teams)
}

fn linked(teams: Teams) -> String {
  linked_to(teams, support.fresh("person"))
}

fn linked_to(teams: Teams, person: String) -> String {
  let assert Ok(code) = mattermost.issue_code(teams.hub.store, person)
  write(teams, support.fresh("id"), "link " <> code)
  let assert [reply] = pass(teams)
  assert string.contains(reply, "This account is linked")
  person
}

pub fn nobody_is_answered_before_they_link_test() -> Nil {
  use teams <- with_teams
  write(teams, "1700000000001", "do something")
  let assert [reply] = pass(teams)
  assert string.contains(reply, "not linked")
  assert string.contains(reply, "/app/mattermost")
  assert string.contains(reply, "\"textFormat\":\"extendedmarkdown\"")
  // Sent again, as the Bot Connector may: handled once.
  write(teams, "1700000000001", "do something")
  assert pass(teams) == []
}

pub fn a_call_that_is_not_signed_for_this_bot_is_refused_test() -> Nil {
  use teams <- with_teams
  let body = activity(teams, "1", "hello", [])
  let key = teams_stand_in.teams_key()
  let with = fn(changed) {
    teams_stand_in.token(key, "RS256", claims(teams, changed))
  }
  let now = teams.context.clock.now()
  let wrong = [
    "",
    "not.a.token",
    with([#("iss", json.string("https://elsewhere.example"))]),
    with([#("aud", json.string("another application"))]),
    with([#("exp", json.int(now - 400))]),
    with([#("nbf", json.int(now + 400))]),
    // A token for another server than the activity names.
    with([#("serviceurl", json.string("https://elsewhere.example"))]),
    teams_stand_in.token(key, "none", claims(teams, [])),
    teams_stand_in.token(
      teams_stand_in.forged_key(),
      "RS256",
      claims(teams, []),
    ),
    teams_stand_in.token(
      teams_stand_in.Key(..key, id: "unknown"),
      "RS256",
      claims(teams, []),
    ),
  ]
  list.each(wrong, fn(token) {
    assert call(teams, token, body) == 401
  })
  // A key of Microsoft that does not stand for Teams.
  let unendorsed =
    teams_stand_in.token(teams_stand_in.other_key(), "RS256", claims(teams, []))
  assert call(teams, unendorsed, body) == 403
  assert call(teams, signed(teams), "{}") == 400
  assert pass(teams) == []
  // The same body with its own token is taken.
  assert call(teams, signed(teams), body) == 200
  let assert [_] = pass(teams)
  Nil
}

pub fn only_a_personal_chat_of_the_tenant_is_read_test() -> Nil {
  use teams <- with_teams
  let conversation = fn(kind) {
    #(
      "conversation",
      json.object([
        #("id", json.string(teams.conversation)),
        #("conversationType", json.string(kind)),
      ]),
    )
  }
  let elsewhere = [
    #(
      "channelData",
      json.object([
        #("tenant", json.object([#("id", json.string("another"))])),
      ]),
    ),
  ]
  let nobody = [#("from", json.object([#("id", json.string("29:1abc"))]))]
  use changed <- list.each([
    [conversation("channel")],
    [conversation("groupChat")],
    elsewhere,
    nobody,
    [#("type", json.string("conversationUpdate"))],
    [#("type", json.string("invoke"))],
  ])
  let body = activity(teams, support.fresh("id"), "hello", changed)
  assert call(teams, signed(teams), body) == 200
  assert pass(teams) == []
}

pub fn a_linked_person_asks_and_gets_the_answer_as_a_block_test() -> Nil {
  use teams <- with_teams
  let person = linked(teams)
  let text = support.fresh("question")
  write(teams, support.fresh("id"), text)
  assert pass(teams) == []
  mattermost_support.finish(
    teams.hub,
    mattermost_support.claim(teams.hub, text),
  )
  let assert [reply] = pass(teams)
  assert string.contains(reply, "```\\nthe answer\\n```")
  let assert Ok(_) = teams.context.conversations.find(person, "teams")
  Nil
}

pub fn a_confirmation_is_answered_and_stop_ends_what_runs_test() -> Nil {
  use teams <- with_teams
  let approver = company_people.someone(teams.hub.database, "Teams user")
  let person = linked_to(teams, approver.id)
  write(teams, support.fresh("id"), "stop")
  let assert [nothing] = pass(teams)
  assert string.contains(nothing, "Nothing is running.")
  let text = support.fresh("confirmation")
  write(teams, support.fresh("id"), text)
  assert pass(teams) == []
  let turn = mattermost_support.claim(teams.hub, text)
  assert send_support.send(teams.context, turn, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(teams.context, turn)
  let assert [card] = pass(teams)
  assert string.contains(card, "application/vnd.microsoft.card.hero")
  // Teams sends the text of a pressed button as a message of the person.
  let assert Ok(#(_, rest)) = string.split_once(card, "\"text\":\"approve ")
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  write(teams, support.fresh("id"), "approve " <> value)
  let assert [approved] = pass(teams)
  assert string.contains(approved, "Approved.")
  write(teams, support.fresh("id"), "stop")
  // The same pass may already bring the end of the stopped turn.
  let assert [stopping, ..] = pass(teams)
  assert string.contains(stopping, "Stopping.")
  let assert Ok(session) = teams.context.conversations.find(person, "teams")
  let assert Ok([entry]) =
    sessions.read_session(teams.context.turns, session_id: session)
  let assert Some(found) = entry.turn
  assert found.state == sessions.Stopping || found.state == sessions.Stopped
}

pub fn a_question_of_the_agent_is_answered_by_its_number_test() -> Nil {
  use teams <- with_teams
  let _ = linked(teams)
  let text = support.fresh("question")
  write(teams, support.fresh("id"), text)
  assert pass(teams) == []
  let turn = mattermost_support.claim(teams.hub, text)
  question_support.waits(teams.context, turn, question_support.arguments)
  let assert [card] = pass(teams)
  assert string.contains(card, "Which month?")
  let assert Ok(Some(question)) = questions.open(teams.hub.database, turn.id)
  write(teams, support.fresh("id"), "2")
  let assert [reply] = pass(teams)
  assert string.contains(reply, "Answered")
  let assert Ok(Some(found)) = questions.find(teams.hub.database, question.id)
  assert found.state == questions.Answered("December")
}

pub fn a_message_changed_or_deleted_while_it_waits_test() -> Nil {
  use teams <- with_teams
  let _ = linked(teams)
  let text = support.fresh("second thought")
  let changed = support.fresh("id")
  let deleted = support.fresh("id")
  write(teams, changed, "first thought")
  write(teams, deleted, "never")
  let what = fn(kind, event) {
    [
      #("type", json.string(kind)),
      #(
        "channelData",
        json.object([
          #(
            "tenant",
            json.object([#("id", json.string(teams_stand_in.tenant))]),
          ),
          #("eventType", json.string(event)),
        ]),
      ),
    ]
  }
  let edit =
    activity(teams, changed, text, what("messageUpdate", "editMessage"))
  assert call(teams, signed(teams), edit) == 200
  let delete =
    activity(teams, deleted, "", what("messageDelete", "softDeleteMessage"))
  assert call(teams, signed(teams), delete) == 200
  assert pass(teams) == []
  let _ = mattermost_support.claim(teams.hub, text)
  Nil
}

pub fn a_message_with_a_file_is_refused_test() -> Nil {
  use teams <- with_teams
  let _ = linked(teams)
  let attached = fn(content_type, name) {
    json.object([
      #("contentType", json.string(content_type)),
      #("name", json.string(name)),
    ])
  }
  let body =
    activity(teams, support.fresh("id"), "read this", [
      #(
        "attachments",
        json.preprocessed_array([
          attached("text/html", ""),
          attached(
            "application/vnd.microsoft.teams.file.download.info",
            "plan.pdf",
          ),
        ]),
      ),
    ])
  assert call(teams, signed(teams), body) == 200
  let assert [reply] = pass(teams)
  assert string.contains(reply, "Not accepted")
  // The copy of a formatted text as HTML is no file.
  let text = support.fresh("formatted")
  let body =
    activity(teams, support.fresh("id"), text, [
      #("attachments", json.preprocessed_array([attached("text/html", "")])),
    ])
  assert call(teams, signed(teams), body) == 200
  assert pass(teams) == []
  let _ = mattermost_support.claim(teams.hub, text)
  let assert [Mattermost(api:, ..)] = teams.context.chats
  let assert Error(_) = api.upload("teams-x", "a.csv", <<"1;2":utf8>>)
  Nil
}

/// What the stand-in was asked for since the last look, keys and tokens only.
fn asked(stand: Stand) -> List(String) {
  case process.receive(stand.seen, 0) {
    Ok(AskedKeys(path)) -> [path, ..asked(stand)]
    Ok(AskedToken(of, form)) -> [of <> " " <> form, ..asked(stand)]
    Ok(Posted(..)) | Ok(Refused(..)) -> asked(stand)
    Error(Nil) -> []
  }
}

/// The requests for a token since the last look, and how many messages were
/// posted.
fn tokens_and_posts(stand: Stand) -> #(List(String), Int) {
  case process.receive(stand.seen, 0) {
    Ok(seen) -> {
      let #(tokens, posts) = tokens_and_posts(stand)
      case seen {
        AskedToken(of, form) -> #([of <> " " <> form, ..tokens], posts)
        Posted(..) -> #(tokens, posts + 1)
        AskedKeys(_) | Refused(..) -> #(tokens, posts)
      }
    }
    Error(Nil) -> #([], 0)
  }
}

pub fn keys_and_tokens_are_kept_for_a_while_test() -> Nil {
  use teams <- with_teams
  let now = teams.context.clock.now() * 1000
  let take = fn(key: Key, at) {
    mattermost.teams_receive(
      teams.hub.database,
      teams.hosts,
      teams.bot,
      Some("Bearer " <> teams_stand_in.token(key, "RS256", claims(teams, []))),
      <<activity(teams, support.fresh("id"), "hello", []):utf8>>,
      at,
    )
  }
  let known = teams_stand_in.teams_key()
  let unknown = teams_stand_in.Key(..known, id: "unknown")
  assert take(known, now) == Ok(Nil)
  assert asked(teams.stand) == ["/openid", "/keys"]
  assert take(known, now) == Ok(Nil)
  // A key that nobody knows asks again only after a while.
  let assert Error(_) = take(unknown, now + 1000)
  assert asked(teams.stand) == []
  let assert Error(_) = take(unknown, now + 301_000)
  assert asked(teams.stand) == ["/openid", "/keys"]
  // One token serves several messages.
  poller.pass(teams.context)
  let #(token, posts) = tokens_and_posts(teams.stand)
  assert posts == 2
  let assert [token] = token
  assert string.starts_with(token, teams_stand_in.tenant <> " ")
  assert string.contains(token, "client_secret=stand~in%2Bsecret")
  assert string.contains(token, "scope=https%3A%2F%2Fapi.botframework.com")
}

pub fn the_three_settings_come_together_test() -> Nil {
  let read = fn(values) {
    settings.read(support.reader(dict.from_list(values)))
  }
  let id = #("KUMONREN_TEAMS_APP_ID", string.uppercase(teams_stand_in.app_id))
  let password = #("KUMONREN_TEAMS_APP_PASSWORD", "secret")
  let tenant = #("KUMONREN_TEAMS_TENANT_ID", teams_stand_in.tenant)
  assert read([id, password, tenant])
    == Ok([
      settings.Teams(teams_stand_in.app_id, "secret", teams_stand_in.tenant),
    ])
  assert read([#(id.0, ""), #(password.0, ""), #(tenant.0, "")]) == Ok([])
  assert read([id, password]) == Error(settings.NotSet(tenant.0))
  assert read([id, tenant]) == Error(settings.NotSet(password.0))
  assert read([password, tenant]) == Error(settings.NotSet(id.0))
  // The ids go into the address of every call for a token.
  assert read([id, password, #(tenant.0, "../x")])
    == Error(settings.NotSuchToken(tenant.0))
}
