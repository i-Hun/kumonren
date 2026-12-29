import gleam/option.{None, Some}
import storage
import task_assignments
import task_erasure
import task_goals
import task_models
import task_priority
import task_threads
import tasks
import tasks/database
import tasks/database/sql

pub fn a_purpose_is_scoped_and_a_pin_survives_reconfiguration_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("team/")
  let other = database.fresh("team/")
  let set = fn(value, key) {
    task_models.configure_purpose(db, board, "judge", value, key)
  }
  assert set(Some("strong"), "first") == Ok(tasks.Applied)
  assert set(Some("cheap"), "first") == Error(tasks.IdReused)
  assert task_models.purposes(db, other) == Ok([])
  let pin = task_models.pin(db, board, "judge", "work", _, "judge")
  assert pin("strong") == Ok(#("strong", "judge"))
  assert set(Some("cheap"), "next") == Ok(tasks.Applied)
  assert pin("cheap") == Ok(#("strong", "judge"))
  assert task_models.purposes(db, board) == Ok([#("judge", "cheap")])
  assert task_erasure.board(db, board) == Ok(Nil)
  assert task_models.purposes(db, board) == Ok([])
  assert pin("cheap") == Ok(#("cheap", "judge"))
}

pub fn backups_leave_with_their_board_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/")
  let other = database.fresh("person/")
  let set = fn(board) {
    task_models.configure_backups(db, board, "chat", ["b", "c"], "key")
  }
  assert set(board) == Ok(tasks.Applied)
  assert set(other) == Ok(tasks.Applied)
  assert task_erasure.board(db, board) == Ok(Nil)
  assert task_models.backups(db, board) == Ok([])
  assert task_models.backups(db, other) == Ok([#("chat", ["b", "c"])])
}

pub fn a_card_follows_the_board_then_its_originating_chat_until_start_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let board = database.fresh("person/")
  let task = database.fresh("task")
  let create = fn(model, chat) {
    tasks.create_card(
      store,
      board,
      task,
      "Title",
      "Body",
      task_assignments.no_review,
      [],
      None,
      model,
      chat,
      task_priority.normal,
    )
  }
  assert create(None, Some("chat")) == Ok(tasks.Applied)
  let shown = fn() {
    let card = database.get(store, board, task)
    assert tasks.list_board(store, board) == Ok([card])
    assert tasks.list(store, board) == Ok([card])
    #(card.model, card.model_source)
  }
  assert shown() == #(Some("chat"), Some("chat"))
  assert task_models.configure(db, board, Some("cheap"), "set")
    == Ok(tasks.Applied)
  assert shown() == #(Some("cheap"), Some("setting"))
  assert task_models.setting(db, board) == Ok(Some("cheap"))
  assert task_models.choose(db, board, task, 0, Some("specific"), "pick")
    == Ok(tasks.Applied)
  assert shown() == #(Some("specific"), Some("card"))
  assert create(None, Some("chat")) == Ok(tasks.Repeated)
  assert create(Some("specific"), Some("chat")) == Error(tasks.IdReused)
  assert create(None, Some("other")) == Error(tasks.IdReused)
  assert task_models.configure(db, board, None, "clear") == Ok(tasks.Applied)
  assert shown() == #(Some("specific"), Some("card"))
  assert task_models.choose(db, board, task, 0, None, "inherit")
    == Ok(tasks.Applied)
  assert shown() == #(Some("chat"), Some("chat"))
  assert task_models.configure(db, board, Some("cheap"), "set")
    == Ok(tasks.Repeated)
  assert task_models.choose(db, board, task, 0, Some("specific"), "pick")
    == Ok(tasks.Repeated)
  assert shown() == #(Some("chat"), Some("chat"))
}

pub fn an_attempt_keeps_its_model_until_released_even_after_lease_recovery_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let board = database.fresh("team/")
  let task = database.task(store, board, [])
  let claim = fn(key, worker) {
    tasks.claim(store, board, task, worker, key, 60, None)
  }
  let displayed = fn() { database.get(store, board, task).model }
  assert task_models.configure(db, board, Some("first"), "set")
    == Ok(tasks.Applied)
  let key = database.fresh("key")
  assert claim(key, "agent/alice") == Ok(tasks.Lease(1, 60))
  assert task_models.configure(db, board, Some("later"), "next")
    == Ok(tasks.Applied)
  let assert Ok(tasks.Lease(1, _)) = claim(key, "agent/alice")
  assert displayed() == Some("first")
  assert task_models.choose(db, board, task, 1, Some("wrong"), "running")
    == Error(tasks.NotAllowed)
  database.expire(db, task)
  assert task_models.choose(db, board, task, 1, Some("wrong"), "expired")
    == Error(tasks.NotAllowed)
  let recover = fn() {
    task_threads.recover(store, board, task, "agent/alice/1", 1, 60, None)
  }
  assert recover() == Ok(tasks.Lease(2, 60))
  let assert Ok(tasks.Lease(2, _)) = recover()
  assert displayed() == Some("first")
  assert tasks.release(store, board, task, 2) == Ok(tasks.Applied)
  assert displayed() == Some("later")
  assert task_models.choose(db, board, task, 0, None, "stale")
    == Error(tasks.StaleClaim)
  assert task_models.choose(db, board, task, 2, Some("retry"), "new")
    == Ok(tasks.Applied)
  assert claim(database.fresh("key"), "agent/alice") == Ok(tasks.Lease(3, 60))
  assert tasks.block(store, board, task, 3, tasks.NeedsInput, "question")
    == Ok(tasks.Applied)
  assert displayed() == Some("retry")
  assert tasks.unblock(store, board, task, 3) == Ok(tasks.Applied)
  assert task_models.choose(db, board, task, 3, None, "clear")
    == Ok(tasks.Applied)
  assert displayed() == Some("later")
  let assert Ok([first, recovered, last]) =
    task_assignments.attempts(store, board, task)
  assert first.model == Some("first")
  assert recovered.model == Some("first")
  assert last.model == Some("retry")
}

pub fn only_the_seen_expired_personal_attempt_can_be_replaced_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  let choose = fn(revision, model, key) {
    task_models.choose(db, board, task, revision, Some(model), key)
  }
  assert choose(0, "retired", "first") == Ok(tasks.Applied)
  let key = database.fresh("key")
  assert database.claim(store, board, task, key) == Ok(tasks.Lease(1, 60))
  assert choose(1, "next", "retry") == Error(tasks.NotAllowed)
  database.expire(db, task)
  assert choose(0, "next", "retry") == Error(tasks.StaleClaim)
  assert choose(0, "retired", "first") == Ok(tasks.Repeated)
  let expired = database.get(store, board, task)
  assert expired.status == tasks.Running && expired.model == Some("retired")
  assert expired.lease_expired
  assert tasks.list_board(store, board) == Ok([expired])
  assert choose(1, "next", "retry") == Ok(tasks.Applied)
  let ready = database.get(store, board, task)
  assert ready.status == tasks.Ready && ready.claim_no == 1
  assert !ready.lease_expired
  assert ready.model == Some("next") && ready.model_source == Some("card")
  assert database.claim(store, board, task, key) == Error(tasks.StaleClaim)
  assert database.start(store, board, task) == 2
  database.expire(db, task)
  assert choose(1, "next", "retry") == Ok(tasks.Repeated)
  assert choose(1, "other", "retry") == Error(tasks.IdReused)
  assert choose(1, "other", "late") == Error(tasks.StaleClaim)
  assert database.status(store, board, task) == tasks.Running
  let assert Ok([first, second]) = task_assignments.attempts(store, board, task)
  assert first.model == Some("retired")
  assert second.model == Some("next")
}

pub fn an_expired_personal_attempt_without_a_model_can_reset_to_the_board_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  assert database.start(store, board, task) == 1
  database.expire(db, task)
  assert task_models.configure(db, board, Some("next"), "setting")
    == Ok(tasks.Applied)
  assert database.get(store, board, task).model == None
  assert task_models.choose(db, board, task, 1, None, "reset")
    == Ok(tasks.Applied)
  let ready = database.get(store, board, task)
  assert ready.status == tasks.Ready && ready.model_source == Some("setting")
  assert database.start(store, board, task) == 2
  let assert Ok([legacy, retry]) = task_assignments.attempts(store, board, task)
  assert legacy.model == None
  assert retry.model == Some("next")
}

pub fn settlement_cannot_take_a_ready_card_on_its_next_model_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("team/")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  assert task_models.configure(db, board, Some("old"), "set")
    == Ok(tasks.Applied)
  let assert Ok(lease) =
    tasks.claim(
      store,
      board,
      task,
      "agent/alice",
      database.fresh("key"),
      60,
      None,
    )
  assert tasks.release(store, board, task, lease.claim_no) == Ok(tasks.Applied)
  assert task_models.choose(db, board, task, 1, Some("next"), "pick")
    == Ok(tasks.Applied)
  let stale = fn() {
    task_threads.recover(store, board, task, "agent/alice/1", 1, 60, None)
  }
  assert stale() == Error(tasks.StaleClaim)
  let card = database.get(store, board, task)
  assert card.status == tasks.Ready && card.model == Some("next")
  let assert Ok(_) =
    tasks.claim(
      store,
      board,
      task,
      "agent/bob",
      database.fresh("key"),
      60,
      None,
    )
  database.expire(db, task)
  assert stale() == Error(tasks.StaleClaim)
}

pub fn dispatch_uses_the_exact_turn_even_outside_the_task_lease_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let board = database.fresh("person/")
  let bind = fn(turn) {
    let task = database.task(store, board, [])
    let claim = database.start(store, board, task)
    let run = task_threads.Run(board, task, claim, "session", turn, "ann")
    assert task_threads.bind(db, run) == Ok(True)
    database.expire(db, task)
  }
  let turn = database.fresh("turn")
  let legacy = database.fresh("turn")
  assert task_models.for_turn(db, turn) == Ok(None)
  bind(legacy)
  assert task_models.configure(db, board, Some("executor"), "key")
    == Ok(tasks.Applied)
  bind(turn)
  assert task_models.configure(db, board, Some("different"), "new")
    == Ok(tasks.Applied)
  assert task_models.for_turn(db, turn) == Ok(Some(Some("executor")))
  assert task_models.for_turn(db, legacy) == Ok(Some(None))
}

pub fn a_person_attempt_has_no_model_even_on_a_configured_board_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let board = database.fresh("team/")
  let task = database.task(store, board, [])
  assert task_models.configure(db, board, Some("cheap"), "set")
    == Ok(tasks.Applied)
  let assert Ok(_) =
    tasks.claim(
      store,
      board,
      task,
      "person/ann",
      database.fresh("key"),
      60,
      None,
    )
  let assert Ok([attempt]) = task_assignments.attempts(store, board, task)
  assert attempt.model == None
}

pub fn changing_a_model_invalidates_only_the_schedules_that_depend_on_it_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("team/")
  let store = tasks.postgres(db)
  let goals = task_goals.postgres(db)
  let inherited = database.task(store, board, [])
  let chosen = database.task(store, board, [inherited])
  assert task_models.choose(db, board, chosen, 0, Some("chosen"), "pick")
    == Ok(tasks.Applied)
  let before = database.get(store, board, inherited)
  assert task_goals.schedule_if_current(goals, before, 111, "alice") == Ok(Nil)
  assert task_goals.schedule(goals, chosen, 222, "bob") == Ok(Nil)
  assert task_models.configure(db, board, Some("new"), "set")
    == Ok(tasks.Applied)
  let assert Ok(changed) = task_goals.plan(goals, inherited)
  let assert Ok(unchanged) = task_goals.plan(goals, chosen)
  assert changed.start == None
  assert unchanged.start == Some(task_goals.Start(222, "bob"))
  assert task_goals.schedule_if_current(goals, before, 111, "alice")
    == Error(tasks.NotAllowed)
  assert task_models.choose(db, board, chosen, 0, None, "inherit")
    == Ok(tasks.Applied)
  let assert Ok(cleared) = task_goals.plan(goals, chosen)
  assert cleared.start == None
}

pub fn a_model_edit_waiting_for_the_card_rechecks_its_status_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  let outcome =
    database.while_changed(
      db,
      fn(tx) { sql.force_status(tx, task, "cancelled") },
      fn() { task_models.choose(db, board, task, 0, Some("late"), "key") },
    )
  assert outcome == Error(tasks.NotAllowed)
}

pub fn setting_plan_and_receipts_belong_to_one_board_and_leave_with_it_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let board = database.fresh("person/")
  let other = database.fresh("person/")
  let task = database.task(store, board, [])
  assert task_models.setting(db, board) == Ok(None)
  assert task_models.configure(db, board, Some("cheap"), "key")
    == Ok(tasks.Applied)
  assert task_models.configure(db, board, Some("wrong"), "key")
    == Error(tasks.IdReused)
  assert task_models.setting(db, other) == Ok(None)
  assert task_models.choose(db, other, task, 0, Some("wrong"), "pick")
    == Error(tasks.UnknownTask)
  let plan = fn(board, digest) {
    use tx <- storage.transaction(db, on_failure: tasks.failure)
    task_models.plan(tx, board, "key", digest)
  }
  assert plan(board, "all") == Ok(tasks.Applied)
  assert plan(board, "all") == Ok(tasks.Repeated)
  assert plan(board, "truncated") == Error(tasks.IdReused)
  assert plan(other, "other") == Ok(tasks.Applied)
  assert task_erasure.board(db, board) == Ok(Nil)
  assert task_models.setting(db, board) == Ok(None)
  assert plan(board, "replacement") == Ok(tasks.Applied)
  assert task_models.configure(db, board, Some("other"), "key")
    == Ok(tasks.Applied)
}
