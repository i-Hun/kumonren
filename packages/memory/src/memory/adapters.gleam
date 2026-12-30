//// The PostgreSQL adapters of all slices, as one store.

import memory/add_record/postgres as add_record
import memory/correct_record/postgres as correct_record
import memory/delete_record/postgres as delete_record
import memory/list_records/postgres as list_records
import memory/list_team_records/postgres as list_team_records
import memory/ports
import memory/share_record/postgres as share_record
import pog

/// Every step checks the access again, together with its change.
pub fn postgres(database: pog.Connection) -> ports.Store {
  ports.Store(
    add: fn(person, record_id, text, turn, agent) {
      add_record.add(database, person, record_id, text, turn, agent)
    },
    list_own: list_records.list(database, _),
    list_team: fn(person, team) {
      list_team_records.list(database, person, team)
    },
    correct: fn(named, text) { correct_record.correct(database, named, text) },
    delete: delete_record.delete(database, _),
    share: share_record.share(database, _),
  )
}
