//// Erasure on PostgreSQL: a text goes through a conversation, and
//// afterwards no table of the database holds it.

import agent_fence
import audit
import erasure
import files
import gleam/bit_array
import gleam/dynamic/decode
import gleam/http.{Delete}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp
import hub/api_session_support
import hub/company
import hub/context.{type Context, Context}
import hub/conversation_list_support
import hub/erase
import hub/gateway
import hub/maintenance
import hub/operator
import hub/question_support
import hub/quiet_conversations
import hub/restore
import hub/retention_setting
import hub/support.{type Turn}
import hub/turn_sandbox
import mattermost
import memory
import models
import people
import pog
import session_machines
import sessions
import skill_hub
import task_assignments
import task_disks
import task_models
import tasks
import triggers
import wisp/simulate

/// The tables in which a row holds the text somewhere, as `schema.table`.
pub fn holding(database: pog.Connection, text: String) -> List(String) {
  let row = decode.at([0], decode.string)
  let assert Ok(found) =
    pog.query(
      "select t.table_schema || '.' || t.table_name
       from information_schema.tables t
       where t.table_type = 'BASE TABLE'
         and t.table_schema not in ('pg_catalog', 'information_schema')
         and position($1 in query_to_xml(
           format('select r::text from %I.%I r', t.table_schema, t.table_name),
           false, false, '')::text) > 0
       order by 1",
    )
    |> pog.parameter(pog.text(text))
    |> pog.returning(row)
    |> pog.execute(database)
  found.rows
}

fn with_hub(run: fn(Context, pog.Connection, String) -> Nil) -> Nil {
  use database <- support.with_database
  // Letters and digits only, so that no table stores it escaped.
  let marker = support.fresh("erasemarker") |> string.replace("-", "x")
  let answering =
    models.provider(fn(_) {
      Ok(models.Answer(
        model: support.configuration().model,
        output: marker <> " from the model",
        input_tokens: 100,
        output_tokens: 10,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
      ))
    })
  let context =
    Context(
      ..support.hub(database, Some(answering)),
      send: Some(gateway.Gateway("http://receiver/send", fn(_) { Ok("sent") })),
      approval_seconds: 600,
    )
  support.drain(context)
  run(support.in_sandbox(context, support.fresh("box")), database, marker)
}

fn event(kind: String, fields: List(#(String, json.Json))) -> json.Json {
  json.object([#("kind", json.string(kind)), ..fields])
}

fn claim(context: Context, session: String, text: String) -> Turn {
  let assert #(202, _) = support.message(context, session, text)
  let #(claim_key, body) = support.claim_until(context, text, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

/// A file, a journal, a saved model answer and a question, all with the text.
/// The turn then waits for its person, so erasure has to stop it.
fn talk(context: Context, session: String, marker: String) -> Turn {
  // The local user names a conversation by its id.
  let assert Ok(_) =
    files.attach(
      context.database,
      context.bucket,
      session_id: session,
      person_id: people.local_user.id,
      name: marker <> ".txt",
      content: bit_array.from_string(marker),
    )
  let turn = claim(context, session, marker <> " question")
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", "e-1", [
      #(
        "events",
        json.preprocessed_array([
          event("user", [#("text", json.string(marker <> " asked"))]),
        ]),
      ),
    ])
  let assert #(200, _) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m-1",
      support.model_body(context.model),
    )
  question_support.waits(
    context,
    turn,
    "{\"question\":\""
      <> marker
      <> "?\",\"options\":[\""
      <> marker
      <> "\",\"no\"],\"default\":\"no\",\"wait_minutes\":30}",
  )
  turn
}

fn remove(context: Context, session: String) -> #(Int, String) {
  let request =
    simulate.request(Delete, "/api/v1/sessions/" <> session <> "/content")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  support.send(context, request)
}

pub fn a_deleted_conversation_leaves_no_text_in_the_database_test() -> Nil {
  use context, database, marker <- with_hub
  let session = support.fresh("s")
  let _ = talk(context, session, marker)
  let before = holding(database, marker)
  use table <- list.each([
    "files.file", "history.event", "models.answer", "questions.question",
    "sessions.message",
  ])
  assert list.contains(before, table)

  assert remove(context, session) == #(204, "")
  assert holding(database, marker) == []
  // A repeat finds nothing more to do.
  assert remove(context, session) == #(204, "")
  let #(_, body) = support.read(context, session)
  assert !string.contains(body, marker)
}

pub fn an_older_copy_is_erased_again_test() -> Nil {
  use context, database, marker <- with_hub
  let session = support.fresh("s")
  let _ = talk(context, session, marker)
  // As in a rights file of a later day, which the restored database lacks.
  let later = erasure.Tombstone(erasure.Conversation(session), 1)

  let assert Ok(1) = erase.again(database, [later])
  assert holding(database, marker) == []
  let assert Ok(0) = erase.again(database, [later])
  let assert Ok(rights) = restore.rights_now(database)
  assert string.contains(rights, "erased\tconversation\t" <> session <> "\t")
}

pub fn a_person_is_erased_by_the_command_test() -> Nil {
  use context, database, marker <- with_hub
  let #(context, _, member) =
    api_session_support.company(context, "Erased " <> support.fresh("p"))
  let person = find(context, member)
  let _ = conversation_list_support.say(context, person, None, "plans", marker)
  let assert Ok(_) =
    memory.add(
      memory.postgres(database),
      person: member,
      record_id: support.fresh("record"),
      text: marker <> " remembered",
    )
  let card = support.fresh("task")
  let assert Ok(_) =
    tasks.create(
      context.tasks,
      board_id: "person/" <> member,
      task_id: card,
      title: marker,
      body: marker <> " to do",
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: None,
    )
  let assert Ok(_) =
    task_models.configure_backups(
      database,
      "person/" <> member,
      "chat",
      [marker],
      support.fresh("backups"),
    )
  let assert Ok(_) =
    triggers.create(
      database,
      person_id: member,
      draft: triggers.draft(
        None,
        "daily",
        marker <> " every day",
        None,
        triggers.cron("0 9 * * *", "UTC"),
        None,
        triggers.kept,
      ),
      now: now(),
    )
  let assert Ok(_) =
    skill_hub.save_draft(
      skill_hub.postgres(database),
      scopes: ["personal/" <> member],
      scope: "personal/" <> member,
      name: "own-way",
      version: 1,
      files: [
        skill_hub.File(
          "SKILL.md",
          "---\nname: own-way\ndescription: "
            <> marker
            <> "\n---\n"
            <> marker
            <> " step\n",
        ),
      ],
      seen: None,
      person: member,
    )
  let assert Ok(_) =
    agent_fence.record_retirement(
      database,
      "personal/" <> member,
      marker,
      1,
      retired: True,
      actor: member,
    )
  // Their WhatsApp account, whose number only this row holds.
  let account = support.fresh("whatsapp")
  let assert Ok(_) =
    pog.query(
      "with linked as (
         insert into mattermost.account (surface, mattermost_user_id, person_id)
         values ('whatsapp', $1, $2)
       )
       insert into mattermost.whatsapp_chat (channel_id, phone, written_ms)
       values ($1, $3, 1)",
    )
    |> pog.parameter(pog.text(account))
    |> pog.parameter(pog.text(member))
    |> pog.parameter(pog.text(marker))
    |> pog.execute(database)
  assert list.contains(holding(database, marker), "mattermost.whatsapp_chat")

  // The disk of their open card goes with them.
  let disk = turn_sandbox.of_card("person/" <> member, card)
  let assert Ok(Nil) =
    task_disks.keep(database, task_disks.Disk(disk, "person/" <> member, card))
  let assert Ok(#(_, bearer)) = session_machines.register(database, member, "")
  let assert Ok(said) = operator.run(database, operator.Erase(member))
  assert session_machines.claim(database, bearer)
    == Error(session_machines.Denied)
  assert string.contains(said, "1 conversations")
  assert holding(database, marker) == []
  let assert Ok(disks) = erasure.pending_disks(database)
  assert list.contains(disks, member)
  assert list.contains(disks, disk)
  let assert Ok(Nil) = erasure.disk_removed(database, member)
  let assert Ok(Nil) = erasure.disk_removed(database, disk)
  Nil
}

pub fn erasing_a_person_removes_only_their_pushed_group_messages_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(_, _, member) =
    api_session_support.company(context, "Erased " <> support.fresh("p"))
  let account = support.fresh("telegram")
  let store = mattermost.postgres(database, mattermost.on_telegram)
  let assert Ok(code) = mattermost.issue_code(store, member)
  let assert Ok(Some(_)) = mattermost.link(store, code, account)
  let room = support.fresh("group")
  let removed = support.fresh("removed")
  let remains = support.fresh("remains")
  keep_pushed_group_message(database, room, 1, account, removed, days_ago: 0)
  keep_pushed_group_message(
    database,
    room,
    2,
    support.fresh("other"),
    remains,
    days_ago: 0,
  )
  let pushed = ["mattermost.pushed_mention", "mattermost.telegram_recent"]
  assert holding(database, removed) == pushed
  let assert Ok(_) = operator.run(database, operator.Erase(member))
  assert holding(database, removed) == []
  assert holding(database, remains) == pushed
}

pub fn unconfigured_telegram_group_history_still_expires_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let room = support.fresh("group")
  let sender = support.fresh("unlinked")
  let old = support.fresh("old")
  let recent = support.fresh("recent")
  keep_pushed_group_message(database, room, 1, sender, old, days_ago: 8)
  keep_pushed_group_message(database, room, 2, sender, recent, days_ago: 6)
  assert list.contains(holding(database, old), "mattermost.telegram_recent")
  run_retention(context, database, retention_setting.keep_all)
  assert !list.contains(holding(database, old), "mattermost.telegram_recent")
  assert list.contains(holding(database, recent), "mattermost.telegram_recent")
}

fn keep_pushed_group_message(
  database: pog.Connection,
  room: String,
  post: Int,
  sender: String,
  text: String,
  days_ago days_ago: Int,
) -> Nil {
  let assert Ok(_) =
    pog.query(
      "with recent as (
         insert into mattermost.telegram_recent
           (room_id, topic_id, root_id, post_id, parent_id, sender_id, author, body, written_ms)
         values ($1, '', '1', $2, 0, $3, 'Display name', $4,
           (extract(epoch from now() - $5::int * interval '1 day') * 1000)::bigint)
         returning written_ms
       )
       insert into mattermost.pushed_mention
         (request_id, room_id, root_id, topic_id, reply_id, parent_id, sender_id, body, written_ms, telegram)
       select $4, $1, '1', '', $2::bigint::text, '', $3, $4, written_ms, true from recent",
    )
    |> pog.parameter(pog.text(room))
    |> pog.parameter(pog.int(post))
    |> pog.parameter(pog.text(sender))
    |> pog.parameter(pog.text(text))
    |> pog.parameter(pog.int(days_ago))
    |> pog.execute(database)
  Nil
}

pub fn only_an_administrator_erases_a_person_over_the_api_test() -> Nil {
  use context, _, _ <- with_hub
  let #(context, _, member) =
    api_session_support.company(context, "Stays " <> support.fresh("p"))
  let person = find(context, member)
  let request = simulate.request(Delete, "/")
  let answer =
    conversation_list_support.call(
      context,
      person,
      Delete,
      "people/{id}/content",
      [member],
      request,
    )
  assert answer == #(403, "{\"error\":\"forbidden\"}")
  assert operator.parse(["erase", member]) == Ok(operator.Erase(member))
}

pub fn an_unknown_person_is_not_erased_test() -> Nil {
  use database <- support.with_database
  let turns = sessions.postgres_turns(database)
  assert erase.person(
      database,
      turns,
      support.fresh("nobody"),
      by: audit.Installation,
    )
    == Error(erase.UnknownPerson)
}

pub fn fresh_conversations_outlive_the_retention_period_test() -> Nil {
  use context, database, marker <- with_hub
  let session = support.fresh("s")
  let _ =
    conversation_list_support.say(
      context,
      people.local_user,
      None,
      session,
      marker,
    )
  let retention =
    retention_setting.Retention(
      conversation_days: Some(3650),
      memory_days: Some(3650),
    )
  run_retention(context, database, retention)
  assert holding(database, marker) != []
}

pub fn conversations_past_the_retention_period_go_test() -> Nil {
  use context, database, marker <- with_hub
  let session = support.fresh("s")
  let _ =
    conversation_list_support.say(
      context,
      people.local_user,
      None,
      session,
      marker,
    )
  // As if it were said long ago. Only this conversation is made old.
  let assert Ok(_) =
    pog.query(
      "with aged as (
         update sessions.message set created_at = now() - interval '900 days'
         where session_id = $1
       )
       update sessions.session set created_at = now() - interval '900 days'
       where session_id = $1",
    )
    |> pog.parameter(pog.text(session))
    |> pog.execute(database)
  let retention =
    retention_setting.Retention(conversation_days: Some(800), memory_days: None)
  run_retention(context, database, retention)
  assert holding(database, marker) == []
}

pub fn one_conversation_that_cannot_go_does_not_keep_the_others_test() -> Nil {
  use context, database, marker <- with_hub
  // Candidates go in the order of their ids, so the bad one is first.
  let bad = support.fresh("a0")
  let good = support.fresh("a1")
  let kept = marker <> "kept"
  let gone = marker <> "gone"
  old_conversation(context, database, bad, kept)
  old_conversation(context, database, good, gone)
  let run = fn(text) {
    let assert Ok(_) = pog.query(text) |> pog.execute(database)
    Nil
  }
  run(
    "create or replace function public.refuse_one() returns trigger
     language plpgsql as $$ begin raise exception 'refused'; end $$",
  )
  run("create trigger refuse_one before delete on sessions.session
     for each row when (old.session_id = '" <> bad <> "')
     execute function public.refuse_one()")
  let turns = sessions.postgres_turns(database)
  let outcome =
    quiet_conversations.erase(
      database,
      days: 800,
      for_ms: quiet_conversations.run_ms,
    )
  run("drop trigger refuse_one on sessions.session")
  let assert Error(erase.NotStored(_)) = outcome
  assert holding(database, gone) == []
  assert holding(database, kept) != []
  let assert Ok(Nil) =
    erase.conversation(database, turns, bad, by: audit.Installation)
  Nil
}

/// A conversation in which something was last said long ago.
fn old_conversation(
  context: Context,
  database: pog.Connection,
  session: String,
  text: String,
) -> Nil {
  let _ =
    conversation_list_support.say(
      context,
      people.local_user,
      None,
      session,
      text,
    )
  let assert Ok(_) =
    pog.query(
      "with aged as (
         update sessions.message set created_at = now() - interval '900 days'
         where session_id = $1
       ),
       finished as (
         update sessions.turn set finished_at = now() - interval '900 days'
         where session_id = $1
       )
       update sessions.session set created_at = now() - interval '900 days'
       where session_id = $1",
    )
    |> pog.parameter(pog.text(session))
    |> pog.execute(database)
  Nil
}

pub fn one_run_of_retention_takes_all_that_is_due_test() -> Nil {
  use context, database, marker <- with_hub
  let gone = marker <> "gone"
  old_conversations(context, database, quiet_conversations.pass_limit + 1, gone)
  let retention = retention_setting.Retention(Some(800), None)
  run_retention(context, database, retention)
  assert holding(database, gone) == []
}

pub fn one_that_cannot_go_does_not_end_the_pass_test() -> Nil {
  use context, database, marker <- with_hub
  // The first of one full pass. A pass with a failure is the last one.
  let bad = support.fresh("a0")
  let gone = marker <> "gone"
  old_conversation(context, database, bad, marker <> "kept")
  old_conversations(context, database, quiet_conversations.pass_limit - 1, gone)
  let run = fn(text) {
    let assert Ok(_) = pog.query(text) |> pog.execute(database)
    Nil
  }
  run(
    "create or replace function public.refuse_one() returns trigger
     language plpgsql as $$ begin raise exception 'refused'; end $$",
  )
  run("create trigger refuse_one before delete on sessions.session
     for each row when (old.session_id = '" <> bad <> "')
     execute function public.refuse_one()")
  let retention = retention_setting.Retention(Some(800), None)
  let assert Ok(task) =
    list.find(maintenance.tasks(retention), fn(task) {
      task.name == "maintenance_retention"
    })
  let outcome = task.run(database, context.bucket)
  run("drop trigger refuse_one on sessions.session")
  let assert Error(maintenance.NotExpired(erase.NotStored(_))) = outcome
  assert holding(database, gone) == []
  let turns = sessions.postgres_turns(database)
  let assert Ok(Nil) =
    erase.conversation(database, turns, bad, by: audit.Installation)
  Nil
}

pub fn a_run_that_ran_out_of_time_leaves_the_rest_test() -> Nil {
  use context, database, marker <- with_hub
  let gone = marker <> "gone"
  old_conversations(context, database, quiet_conversations.pass_limit + 1, gone)
  assert quiet_conversations.erase(database, days: 800, for_ms: 0) == Ok(0)
  assert holding(database, gone) != []
  let assert Ok(erased) =
    quiet_conversations.erase(
      database,
      days: 800,
      for_ms: quiet_conversations.run_ms,
    )
  assert erased >= quiet_conversations.pass_limit + 1
  assert holding(database, gone) == []
}

pub fn a_second_run_finds_nothing_and_does_not_fail_test() -> Nil {
  use context, database, marker <- with_hub
  let gone = marker <> "gone"
  old_conversations(context, database, 2, gone)
  let run = fn() {
    quiet_conversations.erase(
      database,
      days: 800,
      for_ms: quiet_conversations.run_ms,
    )
  }
  let assert Ok(erased) = run()
  assert erased >= 2
  assert holding(database, gone) == []
  assert run() == Ok(0)
}

fn old_conversations(
  context: Context,
  database: pog.Connection,
  count: Int,
  text: String,
) -> Nil {
  use _ <- list.each(list.repeat(Nil, count))
  old_conversation(context, database, support.fresh("b"), text)
}

fn run_retention(
  context: Context,
  database: pog.Connection,
  retention: retention_setting.Retention,
) -> Nil {
  let assert Ok(task) =
    list.find(maintenance.tasks(retention), fn(task) {
      task.name == "maintenance_retention"
    })
  let assert Ok(_) = task.run(database, context.bucket)
  Nil
}

pub fn retention_periods_are_days_or_nothing_test() -> Nil {
  let read = fn(value) {
    retention_setting.read(fn(name) {
      case name {
        "KUMONREN_KEEP_CONVERSATIONS_DAYS" -> value
        _ -> None
      }
    })
  }
  assert read(None) == Ok(retention_setting.keep_all)
  assert read(Some("")) == Ok(retention_setting.keep_all)
  assert read(Some("30")) == Ok(retention_setting.Retention(Some(30), None))
  assert read(Some("0"))
    == Error(company.Invalid("KUMONREN_KEEP_CONVERSATIONS_DAYS"))
}

fn find(context: Context, id: String) -> people.Person {
  let assert Ok(everybody) = people.everybody(context.people)
  let assert Ok(listed) =
    list.find(everybody, fn(listed) { listed.person.id == id })
  listed.person
}

fn now() -> Int {
  timestamp.system_time()
  |> timestamp.to_unix_seconds_and_nanoseconds
  |> fn(parts) { parts.0 }
}
