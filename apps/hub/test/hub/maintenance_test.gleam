//// The scheduled tasks on a real database.

import envoy
import files
import gleam/erlang/atom
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/otp/static_supervisor as supervisor
import gleam/string
import hub/maintenance.{type Task, Task}
import hub/operator
import hub/retention_setting
import hub/support
import images
import jobs
import model_routes
import objects
import pog
import usage

fn fresh(prefix: String) -> String {
  prefix <> "-" <> int.to_string(int.random(1_000_000_000))
}

fn answering(
  name: String,
  answer: Result(Int, maintenance.TaskFailure),
) -> Task {
  Task(name, 3600, 3, fn(_, _) { answer })
}

fn workers(database: pog.Connection, tasks: List(Task)) -> process.Pid {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(started) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(jobs.supervised_as(
      fresh("maintenance_test"),
      url,
      list.map(tasks, maintenance.worker(_, database, objects.in_memory())),
    ))
    |> supervisor.start
  started.pid
}

fn stop(pid: process.Pid) -> Nil {
  let monitor = process.monitor(pid)
  process.unlink(pid)
  process.send_abnormal_exit(pid, atom.create("shutdown"))
  let assert Ok(Nil) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(_) { Nil })
    |> process.selector_receive(within: 20_000)
  Nil
}

fn eventually(check: fn() -> Bool, tries: Int) -> Bool {
  case check() {
    True -> True
    False if tries > 0 -> {
      process.sleep(100)
      eventually(check, tries - 1)
    }
    False -> False
  }
}

fn state(database: pog.Connection, task: Task) -> String {
  case jobs.last_run(database, queue: task.name) {
    Ok(Some(run)) -> run.state
    _ -> ""
  }
}

pub fn two_copies_of_the_hub_ask_for_one_run_of_a_period_test() -> Nil {
  use database <- support.with_database
  let task = answering(fresh("once"), Ok(0))
  assert maintenance.ask(database, task, at: 7200) == Ok(jobs.Enqueued)
  assert maintenance.ask(database, task, at: 10_799) == Ok(jobs.Repeated)
  assert maintenance.ask(database, task, at: 10_800) == Ok(jobs.Enqueued)
}

pub fn the_asking_process_leads_to_a_run_and_a_visible_error_test() -> Nil {
  use database <- support.with_database
  let good = answering(fresh("good"), Ok(1))
  let bad =
    answering(
      fresh("bad"),
      Error(maintenance.JobsNotDropped(jobs.Failed("the disk is full"))),
    )
  let running = workers(database, [good, bad])
  let assert Ok(asking) =
    maintenance.start(database, [good, bad], period_ms: 100)
  assert eventually(fn() { state(database, good) == "completed" }, 150)
  assert eventually(fn() { state(database, bad) == "retryable" }, 150)
  process.unlink(asking.pid)
  process.kill(asking.pid)
  let assert Ok(report) = maintenance.report(database, [good, bad])
  assert string.contains(report, good.name <> ": completed, attempt 1")
  assert string.contains(report, "the disk is full")
  stop(running)
}

pub fn a_task_that_never_ran_is_reported_so_test() -> Nil {
  let task = answering(fresh("never"), Ok(0))
  use database <- support.with_database
  assert maintenance.report(database, [task]) == Ok(task.name <> ": not run")
}

pub fn finished_jobs_are_forgotten_after_their_time_test() -> Nil {
  use database <- support.with_database
  let task = answering(fresh("old"), Ok(0))
  let running = workers(database, [task])
  let assert Ok(_) = maintenance.ask(database, task, at: 0)
  assert eventually(fn() { state(database, task) == "completed" }, 150)
  stop(running)
  let assert Ok(_) = jobs.drop_finished(database, older_than_seconds: 3600)
  assert maintenance.ask(database, task, at: 0) == Ok(jobs.Repeated)
  process.sleep(1100)
  let assert Ok(dropped) = jobs.drop_finished(database, older_than_seconds: 1)
  assert dropped >= 1
  assert maintenance.ask(database, task, at: 0) == Ok(jobs.Enqueued)
}

pub fn money_of_a_request_that_was_not_sent_returns_test() -> Nil {
  use database <- support.with_database
  let store = usage.postgres(database)
  let account = fresh("account")
  let turn_id = fresh("turn")
  let assert Ok(Nil) =
    usage.set_budget(store, account:, period: "p", limit_micro: 1000)
  let reserve = fn(request_id) {
    let assert Ok(usage.Done) =
      usage.reserve(
        store,
        request_id:,
        turn_id:,
        account:,
        period: "p",
        route: "route",
        request_digest: "digest",
        price_version: "v",
        maximum_micro: 100,
        turn_limit_micro: 1000,
        turn_request_limit: 10,
        shares: [],
      )
    Nil
  }
  let lost = fresh("lost")
  let sent = fresh("sent")
  reserve(lost)
  reserve(sent)
  let assert Ok(Nil) = usage.mark_sent(store, request_id: sent)
  // A young reservation may still be sent.
  let assert Ok(_) =
    maintenance.release_unsent(database, older_than_seconds: 3600)
  assert usage.turn_costs(database, [turn_id])
    == Ok([#(turn_id, usage.TurnCost(0, 200))])
  process.sleep(1100)
  let assert Ok(released) =
    maintenance.release_unsent(database, older_than_seconds: 1)
  assert released >= 1
  assert usage.turn_costs(database, [turn_id])
    == Ok([#(turn_id, usage.TurnCost(0, 100))])
  assert usage.mark_sent(store, request_id: lost)
    == Error(usage.AlreadyReleased)
  assert maintenance.release_unsent(database, older_than_seconds: 1) == Ok(0)
}

/// A repeat of a request comes within the days that its turn may wait.
pub fn marks_of_refused_sends_are_forgotten_after_their_time_test() -> Nil {
  use database <- support.with_database
  let old = fresh("refused")
  let young = fresh("refused")
  list.each([#(old, "31 days"), #(young, "29 days")], fn(entry) {
    let assert Ok(_) =
      pog.query(
        "insert into models.refused_send (request_id, created_at)
         values ($1, now() - $2::text::interval)",
      )
      |> pog.parameter(pog.text(entry.0))
      |> pog.parameter(pog.text(entry.1))
      |> pog.execute(database)
    Nil
  })
  list.each(maintenance.tasks(retention_setting.keep_all), fn(task) {
    case task.name {
      "maintenance_old_route_marks" -> {
        let assert Ok(_) = task.run(database, objects.in_memory())
        Nil
      }
      _ -> Nil
    }
  })
  assert model_routes.is_refused(database, old) == Ok(False)
  assert model_routes.is_refused(database, young) == Ok(True)
}

pub fn every_task_of_the_list_runs_and_the_operator_sees_it_test() -> Nil {
  use database <- support.with_database
  // Other tests leave files whose buckets are gone.
  let bucket = objects.in_memory()
  let assert Ok(of_files) = files.object_names(database)
  let assert Ok(of_images) = images.object_names(database)
  let assert Ok(dropped) = objects.dropped(database)
  list.each(list.flatten([of_files, of_images, dropped]), fn(name) {
    bucket.put(name, <<>>)
  })
  list.each(maintenance.tasks(retention_setting.keep_all), fn(task) {
    let assert Ok(_) = task.run(database, bucket)
    Nil
  })
  assert operator.parse(["maintenance"]) == Ok(operator.Maintenance)
}
