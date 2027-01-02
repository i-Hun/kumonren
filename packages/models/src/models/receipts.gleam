import gleam/option.{type Option}
import models/complete/series
import models/find_answer/postgres as finds
import models/ports
import models/save_answer/postgres as saves
import pog
import storage

pub fn last_input(
  database: pog.Connection,
  request_id: String,
  model: String,
) -> Result(Option(#(Int, Int)), storage.Failure) {
  finds.last_input(database, series.attempt_ids(request_id), model)
}

pub fn postgres(database: pog.Connection) -> ports.Answers {
  ports.Answers(find: finds.find(database, _), save: fn(id, saved) {
    saves.save(database, id, saved)
  })
}
