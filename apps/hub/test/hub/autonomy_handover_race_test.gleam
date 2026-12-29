//// A handover uses the settings and task state current when it takes effect.

import autonomy_store
import gleam/erlang/process
import gleam/http
import gleam/list
import gleam/option.{None, Some}
import hub/api_session_support as browser
import hub/delegation_support as turns
import hub/sql
import hub/stuck_support as board
import hub/support
import person_autonomy
import pog
import storage
import task_assignments
import task_personal
import task_plans
import task_stuck
import tasks

pub fn a_plan_stays_held_when_its_conversation_is_restricted_test() -> Nil {
  use owner <- board.with_owner
  use writer <- support.with_database
  let #(name, turn) = board.chat(owner)
  let assert Ok(session) = owner.context.conversations.find(owner.id, name)
  let board_id = "person/" <> owner.id
  let project = support.fresh("project")
  let part = support.fresh("part")
  let draft = support.fresh("draft")
  let assert Ok(Nil) = {
    use tx <- storage.transaction(writer, tasks.failure)
    let create = fn(id, assignee) {
      let assert Ok(_) =
        tasks.create(
          tasks.postgres(tx),
          board_id,
          id,
          "Card",
          "",
          task_assignments.no_review,
          [],
          Some(assignee),
        )
      task_personal.origin(tx, board_id, id, session, turn.id)
    }
    let assert Ok(Nil) = create(draft, "draft")
    list.try_each([project, part], fn(id) {
      let assert Ok(Nil) = create(id, "agent")
      task_plans.join(tx, id, project, True)
    })
  }
  turns.finish(owner.context, turn, "Planned")
  board.allow(owner, person_autonomy.Plan)
  board.allow(owner, person_autonomy.Idea)
  let path = "/api/v1/autonomy/waiting"
  let read = browser.ask(owner.browser, http.Get, path)
  assert support.send(owner.context, read) == #(200, "{\"cards\":3}")

  let done = process.new_subject()
  let assert Ok(Nil) = {
    use tx <- storage.transaction(writer, tasks.failure)
    let assert Ok(Nil) =
      autonomy_store.changed_in_web(
        tx,
        person: owner.id,
        session_id: Some(session),
      )
    let assert Ok(Nil) =
      autonomy_store.set_conversation(
        tx,
        person: owner.id,
        session_id: session,
        value: Some(person_autonomy.Conversation(
          person_autonomy.AskAboutAll,
          None,
        )),
      )
    // Also hold the plan's ordinary board lock while the setting is saved.
    let assert Ok(_) = task_plans.lock_progress(tx, board_id, project)
    process.spawn(fn() {
      let request =
        browser.ask(owner.browser, http.Post, path)
        |> browser.with_key(owner.browser.form_key)
      process.send(done, support.send(owner.context, request))
    })
    await_handover(tx, 200)
    Ok(Nil)
  }
  assert process.receive(done, within: 10_000) == Ok(#(200, "{\"cards\":0}"))
  assert task_plans.membership(writer, board_id, part)
    == Ok(Some(task_plans.Membership(project, True)))
  assert board.waiting(owner) == 0
}

pub fn only_still_waiting_cards_get_notices_during_cancellation_test() -> Nil {
  use db <- support.with_database
  use writer <- support.with_database
  let board = support.fresh("person/qa")
  let origin = support.fresh("qa-chat")
  let cancelled = draft_offer(db, board, origin)
  let current = draft_offer(db, board, origin)
  let queue = fn() { task_stuck.queue_offers(db, board, [cancelled, current]) }
  let done = process.new_subject()
  let assert Ok(before_commit) = {
    use tx <- storage.transaction(writer, tasks.failure)
    let assert Ok(tasks.Applied) =
      tasks.cancel(tasks.postgres(tx), board, cancelled.card.task)
    process.spawn(fn() { process.send(done, queue()) })
    Ok(notice_before_commit(tx, done, 200))
  }
  let queued = case before_commit {
    Some(outcome) -> outcome
    None -> {
      let assert Ok(outcome) = process.receive(done, within: 5000)
      outcome
    }
  }
  assert queued == Ok([current.card.task])
  assert before_commit == None
  let assert Ok(pending) = task_personal.pending(db)
  let notices = list.filter(pending, fn(notice) { notice.board_id == board })
  let #(ideas, other) =
    list.partition(notices, fn(notice) { notice.event == "idea" })
  assert list.map(ideas, fn(notice) { notice.task_id }) == [current.card.task]
  assert list.map(other, fn(notice) { #(notice.task_id, notice.event) })
    == [#(cancelled.card.task, "cancelled")]
  assert queue() == Ok([])
}

pub fn queue_offers_waits_for_the_board_and_commits_with_handover_test() -> Nil {
  use db <- support.with_database
  use writer <- support.with_database
  let board = support.fresh("person/qa")
  let current = draft_offer(db, board, support.fresh("qa-chat"))
  let queued = process.new_subject()
  let done = process.new_subject()
  let assert Ok(before_release) = {
    use tx <- storage.transaction(writer, tasks.failure)
    // There is no held plan, so starting it takes no task locks.
    let assert Ok(Nil) = task_plans.start(tx, board, current.card.task)
    process.spawn(fn() {
      let outcome = {
        use tx <- storage.transaction(db, tasks.failure)
        let saved = task_stuck.queue_offers(tx, board, [current])
        let commit = process.new_subject()
        process.send(queued, commit)
        let assert Ok(Nil) = process.receive(commit, within: 5000)
        saved
      }
      process.send(done, outcome)
    })
    Ok(notice_before_commit(tx, queued, 200))
  }
  let assert Ok(commit) = case before_release {
    Some(commit) -> Ok(commit)
    None -> process.receive(queued, within: 5000)
  }
  let uncommitted = task_personal.pending(writer)
  process.send(commit, Nil)
  assert before_release == None
  assert process.receive(done, within: 5000) == Ok(Ok([current.card.task]))
  let assert Ok(uncommitted) = uncommitted
  assert !list.any(uncommitted, fn(notice) { notice.board_id == board })
  let assert Ok(pending) = task_personal.pending(writer)
  let notices = list.filter(pending, fn(notice) { notice.board_id == board })
  assert list.map(notices, fn(notice) { #(notice.task_id, notice.event) })
    == [#(current.card.task, "idea")]
}

fn draft_offer(
  db: pog.Connection,
  board: String,
  origin: String,
) -> task_stuck.Offer {
  let task = support.fresh("qa-card")
  let assert Ok(tasks.Applied) =
    tasks.create(
      tasks.postgres(db),
      board,
      task,
      "QA draft",
      "",
      task_assignments.no_review,
      [],
      Some("draft"),
    )
  let assert Ok(Nil) = task_personal.origin(db, board, task, origin, "qa")
  task_stuck.Offer(task_stuck.WaitingCard(task, origin, 0, task_stuck.Idea), "")
}

fn notice_before_commit(
  tx: pog.Connection,
  done: process.Subject(a),
  attempts: Int,
) -> option.Option(a) {
  let assert True = attempts > 0
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows {
    [_, ..] -> None
    [] ->
      case process.receive(done, within: 10) {
        Ok(outcome) -> Some(outcome)
        Error(Nil) -> notice_before_commit(tx, done, attempts - 1)
      }
  }
}

fn await_handover(tx: pog.Connection, attempts: Int) -> Nil {
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows {
    [] if attempts > 0 -> {
      process.sleep(10)
      await_handover(tx, attempts - 1)
    }
    _ -> {
      assert waiting.count == 1
    }
  }
}
