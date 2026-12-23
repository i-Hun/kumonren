//// The PostgreSQL adapter of every slice, as one store.

import pog
import tasks/answer/postgres as answer_postgres
import tasks/cancel/postgres as cancel_postgres
import tasks/change_link/postgres as change_link_postgres
import tasks/claim/postgres as claim_postgres
import tasks/create/postgres as create_postgres
import tasks/end_attempt/postgres as end_attempt_postgres
import tasks/get/postgres as get_postgres
import tasks/heartbeat/postgres as heartbeat_postgres
import tasks/list/postgres as list_postgres
import tasks/ports
import tasks/waiting_for/postgres as waiting_for_postgres

pub fn store(db: pog.Connection) -> ports.Store {
  ports.Store(
    create: fn(task) { create_postgres.create(db, task) },
    get: fn(board_id, task_id) { get_postgres.get(db, board_id, task_id) },
    list: fn(board_id) { list_postgres.list(db, board_id) },
    waiting_for: fn(board_id, task_id) {
      waiting_for_postgres.waiting_for(db, board_id, task_id)
    },
    change_link: fn(link, change) {
      change_link_postgres.change_link(db, link, change)
    },
    claim: fn(request) { claim_postgres.claim(db, request) },
    heartbeat: fn(attempt, ttl_seconds) {
      heartbeat_postgres.heartbeat(db, attempt, ttl_seconds)
    },
    end_attempt: fn(attempt, ending) {
      end_attempt_postgres.end_attempt(db, attempt, ending)
    },
    answer: fn(attempt, answer) { answer_postgres.answer(db, attempt, answer) },
    cancel: fn(board_id, task_id) {
      cancel_postgres.cancel(db, board_id, task_id)
    },
  )
}
