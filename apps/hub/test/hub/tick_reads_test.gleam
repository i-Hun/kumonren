import delegation
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp
import hub/company_people
import hub/context.{type Context, Context}
import hub/curator/owner
import hub/delegation_support as split
import hub/send_support
import hub/skill_curator
import hub/skill_version
import hub/split_parts
import hub/split_start
import hub/statement_counter
import hub/steering_postgres_test as inbox
import hub/support
import hub/team_board/settle
import hub/team_board/shared
import jobs
import pog
import sessions
import skill_curation.{Overrides}
import skill_curator as curation_store
import skill_hub
import storage
import task_assignments
import task_priority
import tasks

pub fn a_tick_schedules_the_owner_override_or_installation_period_test() -> Nil {
  use db, heard <- statement_counter.with_database
  let context = support.hub(db, None)
  let now = timestamp.from_unix_seconds(12 * 3600)
  let prefix = support.fresh("cadence")
  let personal = "personal/" <> prefix
  let own = "team/" <> prefix
  let installation = Overrides(..skill_curation.unset, every_hours: Some(6))
  let wanted = Overrides(..skill_curation.unset, every_hours: Some(4))
  let rolled_back = {
    use db <- storage.long_transaction(db, fn(_) { "database failure" })
    let context = Context(..context, database: db)
    let count = fn() {
      statement_counter.statements(heard, fn() {
        assert skill_curator.schedule(context, now) == Ok(Nil)
      })
      |> count_reads(["from skill_hub.curator_setting"])
    }
    let assert Ok(Nil) =
      curation_store.save_settings(db, "installation", installation, by: "test")
    publish(context, personal, "first")
    assert count() == 1
    assert repeated(db, personal, "2") == Ok(jobs.Repeated)
    publish(context, own, "own")
    let assert Ok(Nil) =
      curation_store.save_settings(db, own, wanted, by: "test")
    let personal_override = "personal/" <> prefix <> "-own"
    publish(context, personal_override, "own")
    let assert Ok(Nil) =
      curation_store.save_settings(
        db,
        "person/" <> prefix <> "-own",
        wanted,
        by: "test",
      )
    let defaults =
      list.repeat(Nil, 5)
      |> list.index_map(fn(_, n) {
        let scope = "team/" <> prefix <> "-" <> int.to_string(n)
        publish(context, scope, "shared")
        scope
      })
    assert count() == 1
    assert repeated(db, own, "3") == Ok(jobs.Repeated)
    assert repeated(db, personal_override, "3") == Ok(jobs.Repeated)
    list.each(defaults, fn(scope) {
      assert repeated(db, scope, "2") == Ok(jobs.Repeated)
    })
    Error("rollback fixture")
  }
  assert rolled_back == Error("rollback fixture")
}

fn repeated(
  db: pog.Connection,
  scope: String,
  period: String,
) -> Result(jobs.Receipt, jobs.EnqueueRefusal) {
  jobs.enqueue(
    db,
    queue: "skill_curate",
    key: scope <> ":" <> period,
    payload: json.object([
      #("scope", json.string(scope)),
      #("pass", json.string(period)),
    ])
      |> json.to_string,
    attempts: 2,
  )
}

pub fn an_open_split_tick_leaves_all_unclaimed_parts_ready_test() -> Nil {
  use db, heard <- statement_counter.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  let person = company_people.someone(db, "Split tick").id
  list.each([1, 8], fn(count) {
    let question = support.fresh("Planner")
    let assert Ok(session) =
      context.conversations.open(person, question, support.fresh("session"))
    let assert Ok(_) =
      context.accept_message(
        session,
        support.fresh("question"),
        question,
        person,
      )
    let #(lead, _) = split.take(context, question)
    let parts =
      list.repeat(Nil, count)
      |> list.map(fn(_) { split.part(support.fresh("Queued"), "") })
    let arguments =
      split.arguments(parts, 60)
      |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
    let reply = split.named(context, lead, "tick", arguments)
    assert string.contains(send_support.content(reply), "\"parts\"")
    assert split_parts.refresh(context, lead.id) == Ok(Nil)
    let assert Ok([group]) = delegation.background(db, lead.id)
    let #(result, statements) =
      statement_counter.capture(heard, fn() {
        split_parts.found(context, group)
      })
    let assert Ok(found) = result
    assert count_reads(statements, ["from delegation.attempt"]) == 1
    assert count_reads(statements, ["from sessions.turn", "join sessions.turn"])
      == 1
    assert list.map(found, fn(part) {
        #(part.part.title, part.claimed, part.late)
      })
      == list.map(parts, fn(part) { #(part.title, False, False) })
    let assert Ok(Nil) =
      delegation.close_seen(
        db,
        group.lead_turn_id,
        group.call_id,
        group.generation,
      )
    list.each(found, fn(part) {
      let assert Some(turn) = part.turn
      let assert Ok(_) =
        sessions.stop_turn(context.turns, part.part.session_id, turn.turn_id)
      Nil
    })
    split.finish(context, lead, "Done")
  })
}

fn recovery_split(
  db: pog.Connection,
) -> #(Context, support.Turn, delegation.Split) {
  let context = support.with_sandboxes(support.hub(db, None))
  let person = company_people.someone(db, "Split recovery").id
  let question = support.fresh("Recovery")
  let assert Ok(session) =
    context.conversations.open(person, question, support.fresh("session"))
  let assert Ok(_) =
    context.accept_message(session, support.fresh("question"), question, person)
  let #(lead, claim) = split.take(context, question)
  let call_id = "recover"
  let work = split.two()
  let parts =
    list.index_map(work, fn(part, position) {
      let task_id = delegation.task_id(lead.id, call_id, position)
      let name = shared.conversation_name(1, task_id)
      let assert Ok(session_id) =
        context.conversations.open(person, name, support.fresh("session"))
      delegation.Part(
        position:,
        task_id:,
        session_id:,
        title: part.title,
        instructions: part.instructions,
        agent: part.agent,
      )
    })
  let new =
    delegation.New(
      lead_turn_id: lead.id,
      call_id:,
      background: True,
      lead_session_id: session,
      person:,
      team: "",
      digest: delegation.digest(work, 60),
      lead_agent: "",
      lead_model: support.text_of(claim, "model"),
      wait_seconds: 3600,
    )
  let assert Ok(group) = delegation.add(db, new, parts)
  #(context, lead, group)
}

pub fn a_part_and_its_pass_read_no_message_of_the_lead_test() -> Nil {
  use db, heard <- statement_counter.with_database
  let #(context, lead, group) = recovery_split(db)
  assert split_parts.refresh(context, lead.id) == Ok(Nil)
  let assert [first, _] = group.parts
  let #(worker, _) = split.take(context, first.title)
  let statements =
    statement_counter.statements(heard, fn() {
      let assert #(200, _) =
        support.call(context, worker, worker.token, "renew", "beat", [])
      assert split_parts.refresh(context, lead.id) == Ok(Nil)
    })
  assert count_reads(statements, ["from sessions.turn"]) > 0
  assert count_reads(statements, ["from sessions.message m left join"]) == 0
  let assert Ok(_) =
    sessions.stop_turn(context.turns, group.lead_session_id, lead.id)
  let assert Ok(_) = sessions.confirm_stop(context.turns, lead.id, 1)
  assert split_parts.refresh(context, lead.id) == Ok(Nil)
}

/// Everything else about a running card waits until its turn has ended.
pub fn a_pass_opens_only_the_cards_whose_turn_ended_test() -> Nil {
  use db, heard <- statement_counter.with_database
  let #(context, lead, group) = recovery_split(db)
  let opened = fn() {
    statement_counter.statements(heard, fn() { settle.pass(context) })
    |> count_reads(["where task.board_id = $1 and task.task_id = $2"])
  }
  // Other tests may have left cards that a pass opens each time.
  settle.pass(context)
  let others = opened()
  assert split_parts.refresh(context, lead.id) == Ok(Nil)
  let assert [first, second] = group.parts
  let #(worker, _) = split.take(context, first.title)
  assert opened() == others
  // Half of the lease of one card has passed.
  let left =
    "select (extract(epoch from lease_until - clock_timestamp()) / 3600)::int from tasks.task where task_id = $1"
  let hours = fn(task) {
    let assert Ok(pog.Returned(_, [hours])) =
      pog.query(left)
      |> pog.parameter(pog.text(task))
      |> pog.returning(decode.at([0], decode.int))
      |> pog.execute(db)
    hours
  }
  let assert Ok(_) =
    pog.query(
      "update tasks.task set lease_until = clock_timestamp() + interval '11 hours' where task_id = $1",
    )
    |> pog.parameter(pog.text(first.task_id))
    |> pog.execute(db)
  assert opened() > others
  assert hours(first.task_id) == 24
  split.finish(context, worker, "The result")
  settle.pass(context)
  let board = split_start.board(context, group.person, group.team)
  let status = fn(part: delegation.Part) {
    let assert Ok(card) = shared.get(board, part.task_id)
    card.status
  }
  assert #(status(first), status(second)) == #(tasks.Done, tasks.Running)
  let assert Ok(_) =
    sessions.stop_turn(context.turns, group.lead_session_id, lead.id)
  let assert Ok(_) = sessions.confirm_stop(context.turns, lead.id, 1)
  assert split_parts.refresh(context, lead.id) == Ok(Nil)
}

pub fn a_recovery_tick_does_not_reread_newly_opened_parts_test() -> Nil {
  use db, heard <- statement_counter.with_database
  let #(context, lead, group) = recovery_split(db)
  let parts = group.parts
  let assert Ok(before) = split_parts.found(context, group)
  assert list.map(before, fn(part) { part.turn }) == [None, None]

  let statements =
    statement_counter.statements(heard, fn() {
      assert split_parts.refresh(context, lead.id) == Ok(Nil)
    })
  let assert Ok(Some(open)) = delegation.find(db, lead.id, group.call_id)
  assert !open.closed
  let assert Ok([first, second]) = split_parts.found(context, open)
  assert first.turn != None
  assert second.turn != None

  list.each(parts, fn(part) {
    let #(worker, _) = split.take(context, part.title)
    let assert Ok(sessions.TurnFailed) =
      sessions.fail_turn(context.turns, worker.id, 1, "test_failure")
    Nil
  })
  assert split_parts.refresh(context, lead.id) == Ok(Nil)
  let assert Ok(Some(closed)) = delegation.find(db, lead.id, group.call_id)
  assert closed.closed
  let notices = inbox.pending(context, lead)
  list.each(parts, fn(part) {
    assert list.any(notices, fn(notice) {
      string.contains(notice.1, part.task_id)
      && string.contains(notice.1, "failed test_failure")
    })
  })
  finish_lead(context, lead, notices)

  // The point lookup uses the automated opening's request key; reads needed
  // to start the cards are not executor observations.
  assert_two_batched_observations(statements)
}

pub fn a_cancelled_claim_without_a_turn_does_not_delay_its_sibling_test() -> Nil {
  use db, heard <- statement_counter.with_database
  let #(context, lead, group) = recovery_split(db)
  let assert [cancelled, sibling] = group.parts
  let board = split_start.board(context, group.person, group.team)
  let board_id = shared.id(board)
  let assignee = Some(shared.agent)
  let assert Ok(_) =
    tasks.create_card(
      board.store,
      board_id:,
      task_id: cancelled.task_id,
      title: cancelled.title,
      body: cancelled.instructions,
      acceptance: task_assignments.no_review,
      parents: [],
      assignee:,
      model: None,
      chat_model: None,
      priority: task_priority.normal,
    )
  let assert Ok(_) =
    tasks.claim(
      board.store,
      board_id:,
      task_id: cancelled.task_id,
      assignee:,
      worker_id: shared.agent <> "/" <> group.person,
      claim_key: support.fresh("claim"),
      ttl_seconds: 60,
    )
  let assert Ok(_) =
    tasks.cancel(board.store, board_id:, task_id: cancelled.task_id)
  let assert Ok(tasks.Task(status: tasks.Cancelled, claim_no: 1, ..)) =
    tasks.get(board.store, board_id, cancelled.task_id)

  let statements =
    statement_counter.statements(heard, fn() {
      assert split_parts.refresh(context, lead.id) == Ok(Nil)
    })
  let assert Ok([missing, opened]) = split_parts.found(context, group)
  assert missing.turn == None
  assert opened.turn != None
  let #(worker, _) = split.take(context, sibling.title)
  split.finish(context, worker, "The sibling finished.")
  assert split_parts.refresh(context, lead.id) == Ok(Nil)
  let assert Ok(Some(closed)) = delegation.find(db, lead.id, group.call_id)
  assert !closed.expired
  assert closed.closed
  let notices = inbox.pending(context, lead)
  assert list.any(notices, fn(notice) {
    string.contains(notice.1, sibling.task_id)
    && string.contains(notice.1, "The sibling finished.")
  })
  finish_lead(context, lead, notices)
  assert_two_batched_observations(statements)
}

fn assert_two_batched_observations(statements: List(String)) -> Nil {
  assert count_reads(statements, ["m.automated and m.request_key = $2"]) == 0
  assert count_reads(statements, ["as requested(session_id, position)"]) == 2
  assert count_reads(statements, ["requested.latest <> '' as continued"]) == 2
}

fn finish_lead(
  context: Context,
  lead: support.Turn,
  notices: List(#(Int, String)),
) -> Nil {
  let events =
    list.map(notices, fn(notice) { inbox.correction(notice.0, notice.1) })
  let assert #(200, _) =
    inbox.record(context, lead, support.fresh("record"), events)
  split.finish(context, lead, "Done")
}

fn count_reads(statements: List(String), shapes: List(String)) -> Int {
  list.count(statements, fn(statement) {
    let statement = string.lowercase(string.trim(statement))
    string.starts_with(statement, "select ")
    && list.any(shapes, string.contains(statement, _))
  })
}

fn publish(context: Context, scope: String, name: String) -> Nil {
  let body =
    "---\nname: " <> name <> "\ndescription: Reads rows.\n---\n\nRead.\n"
  let assert Ok(1) =
    skill_version.write(
      owner.stores(context),
      scope:,
      name:,
      files: [skill_hub.File("SKILL.md", body)],
      base: None,
      person: "test",
      publish: True,
    )
  Nil
}
