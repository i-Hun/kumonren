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
pub fn postgres(db: pog.Connection) -> ports.Store {
  ports.Store(
    add: fn(person, record_id, text, turn) {
      add_record.add(db, person, record_id, text, turn)
    },
    list_own: list_records.list(db, _),
    list_team: fn(person, team) { list_team_records.list(db, person, team) },
    correct: fn(named, text) { correct_record.correct(db, named, text) },
    delete: delete_record.delete(db, _),
    share: share_record.share(db, _),
  )
}
