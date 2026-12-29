//// The PostgreSQL adapter of every slice, as one store.

import pog
import tasks/answer/postgres as answer_postgres
import tasks/assign/postgres as assign_postgres
import tasks/attempts/postgres as attempts_postgres
import tasks/cancel/postgres as cancel_postgres
import tasks/change_link/postgres as change_link_postgres
import tasks/claim/postgres as claim_postgres
import tasks/create/postgres as create_postgres
import tasks/end_attempt/postgres as end_attempt_postgres
import tasks/get/postgres as get_postgres
import tasks/heartbeat/postgres as heartbeat_postgres
import tasks/list/postgres as list_postgres
import tasks/ports
import tasks/postgres as shared
import tasks/reorder/postgres as reorder_postgres
import tasks/running/postgres as running_postgres
import tasks/waiting_for/postgres as waiting_for_postgres

/// Every change is one transaction, with its entry in the action log when
/// `journal` asks for one, and with what `tell` writes when an attempt ends.
pub fn store(
  database: pog.Connection,
  journal: shared.Journal,
  tell: shared.Tell,
) -> ports.Store {
  ports.Store(
    create: fn(task) { create_postgres.create(database, journal, task) },
    get: fn(board_id, task_id) { get_postgres.get(database, board_id, task_id) },
    list: fn(board_id, full) { list_postgres.list(database, board_id, full) },
    reorder: fn(request) {
      reorder_postgres.reorder(database, journal, request)
    },
    waiting_for: fn(board_id, task_id) {
      waiting_for_postgres.waiting_for(database, board_id, task_id)
    },
    change_link: fn(link, change) {
      change_link_postgres.change_link(database, journal, link, change)
    },
    claim: fn(request) { claim_postgres.claim(database, journal, request) },
    heartbeat: fn(attempt, ttl_seconds) {
      heartbeat_postgres.heartbeat(database, attempt, ttl_seconds)
    },
    end_attempt: fn(attempt, ending, result) {
      end_attempt_postgres.end_attempt(
        database,
        journal,
        tell,
        attempt,
        ending,
        result,
      )
    },
    answer: fn(attempt, answer, note, proof) {
      answer_postgres.answer(
        database,
        journal,
        tell,
        attempt,
        answer,
        note,
        proof,
      )
    },
    assign: fn(assignment) {
      assign_postgres.assign(database, journal, assignment)
    },
    attempts: fn(board_id, task_id) {
      attempts_postgres.attempts(database, board_id, task_id)
    },
    running: fn(assignee) { running_postgres.running(database, assignee) },
    cancel: fn(board_id, task_id) {
      cancel_postgres.cancel(database, journal, board_id, task_id)
    },
  )
}
