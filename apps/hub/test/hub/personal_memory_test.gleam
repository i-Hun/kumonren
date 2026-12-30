import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http.{type Method, Delete, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/result
import gleam/string
import hub/company_people
import hub/hindsight_stub
import hub/memory_setting
import hub/support
import memory
import people
import pog

const bank = "/v1/default/banks/kumonren-personal"

const own = "local"

type Call {
  Call(method: Method, path: String, body: String)
}

fn added(store: memory.Store, person: String, text: String) -> String {
  let id = support.fresh("m")
  let assert Ok(memory.Applied) =
    memory.add(store, person:, record_id: id, text:)
  id
}

fn share(store: memory.Store, id: String, team: String) -> String {
  let copy = support.fresh("m")
  let assert Ok(memory.Copy(record_id: copy, ..)) =
    memory.share(store, person: own, record_id: id, team:, copy_id: copy)
  copy
}

fn personal(database: pog.Connection, url: String) -> memory.Engine {
  let get =
    support.reader(
      dict.from_list([
        #("KUMONREN_MEMORY_ENGINE", "hindsight-personal"),
        #("KUMONREN_HINDSIGHT_URL", url),
        #("KUMONREN_HINDSIGHT_KEY", string.repeat("h", 32)),
        #("KUMONREN_HINDSIGHT_LOCAL_HTTP", "true"),
      ]),
    )
  let assert Ok(setting) = memory_setting.required(get)
  memory_setting.engine(setting, database)
}

fn scripted(
  database: pog.Connection,
  seen: Subject(Call),
  ids: List(String),
  status: fn(Method, String) -> Int,
) -> memory.Engine {
  let url =
    hindsight_stub.serve(fn(method, path, body) {
      process.send(seen, Call(method, path, body))
      #(status(method, path), hindsight_stub.taken(ids))
    })
  personal(database, url)
}

fn calls(seen: Subject(Call)) -> List(Call) {
  case process.receive(seen, within: 0) {
    Ok(call) -> [call, ..calls(seen)]
    Error(Nil) -> []
  }
}

fn texts(
  database: pog.Connection,
  engine: memory.Engine,
  where: memory.Where,
  query: String,
) -> Result(List(String), memory.Refusal) {
  memory.search(database, engine, person: own, where:, query:, limit: 5)
  |> result.map(list.map(_, fn(record) { record.text }))
}

pub fn personal_recall_never_sends_team_content_or_accepts_team_ids_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let team = company_people.team_of(database, admin, people.local_user.id)
  let foreign = company_people.someone(database, "Other").id
  let store = memory.postgres(database)
  let id = added(store, own, "initial personal text")
  let foreign_id = added(store, foreign, "another person's text")
  let copy = share(store, id, team)
  let team_text = support.fresh("exclusive-team-text")
  assert memory.correct(
      store,
      own,
      Some(team),
      record_id: copy,
      text: team_text,
    )
    == Ok(Nil)

  let seen = process.new_subject()
  let engine =
    scripted(database, seen, [foreign_id, copy, id], fn(_, _) { 200 })
  let assert Ok(Some(_)) = memory.rebuild_index(database, engine)
  let rebuilt = calls(seen)
  let assert [Call(Delete, cleared, _), Call(Put, created, _), ..] = rebuilt
  assert cleared == bank
  assert created == bank
  assert list.any(rebuilt, fn(call) {
    call.method == Post
    && call.path == bank <> "/memories"
    && string.contains(call.body, "initial personal text")
    && string.contains(call.body, "person/" <> own)
  })
  let no_team = fn(call: Call) {
    !string.contains(call.body, team_text)
    && !string.contains(call.body, "team/")
    && !string.contains(call.body, copy)
  }
  assert list.all(rebuilt, no_team)

  assert memory.correct(store, own, None, record_id: id, text: "current text")
    == Ok(Nil)
  assert texts(database, engine, memory.Everywhere, "personal question")
    == Ok(["current text"])
  let assert [Call(Post, recalled, body)] = calls(seen)
  assert recalled == bank <> "/memories/recall"
  assert json.parse(body, decode.at(["tags"], decode.list(decode.string)))
    == Ok(["person/" <> own])

  assert texts(database, engine, memory.InTeam(team), team_text)
    == Ok([team_text])
  assert texts(
      database,
      engine,
      memory.InTeam(support.fresh("team")),
      team_text,
    )
    == Error(memory.NotFound)
  assert calls(seen) == []

  let updated_team_text = support.fresh("updated-team-text")
  assert memory.correct(
      store,
      own,
      Some(team),
      record_id: copy,
      text: updated_team_text,
    )
    == Ok(Nil)
  assert memory.update_index(database, engine) == Ok(memory.Updated([]))
  let assert [Call(Post, retained, body)] = calls(seen)
  assert retained == bank <> "/memories"
  assert string.contains(body, "current text")
  assert !string.contains(body, updated_team_text)
  assert no_team(Call(Post, retained, body))
}

pub fn personal_fallback_stays_personal_before_rebuild_and_on_outage_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let team = company_people.team_of(database, admin, own)
  let store = memory.postgres(database)
  let query = support.fresh("orchard") |> string.replace("-", "")
  let mine = query <> " personal"
  let theirs = query <> " shared"
  let id = added(store, own, mine)
  let copy = share(store, id, team)
  assert memory.correct(store, own, Some(team), record_id: copy, text: theirs)
    == Ok(Nil)

  let legacy = hindsight_stub.finding([], process.new_subject())
  let assert Ok(Some(_)) = memory.rebuild_index(database, legacy)
  let seen = process.new_subject()
  let engine =
    scripted(database, seen, [], fn(_, path) {
      case path == bank <> "/memories/recall" {
        True -> 503
        False -> 200
      }
    })
  assert memory.update_index(database, engine) == Ok(memory.NeedsRebuild)
  assert texts(database, engine, memory.Everywhere, query) == Ok([mine])
  assert calls(seen) == []
  assert memory.search_words(
      database,
      person: own,
      where: memory.Everywhere,
      query:,
      newest: False,
      limit: 5,
    )
    |> result.map(fn(records) {
      list.map(records, fn(record) { record.text }) |> list.sort(string.compare)
    })
    == Ok(list.sort([mine, theirs], string.compare))

  let assert Ok(Some(_)) = memory.rebuild_index(database, engine)
  let _ = calls(seen)
  assert texts(database, engine, memory.Everywhere, query) == Ok([mine])
  let assert [Call(Post, recalled, _)] = calls(seen)
  assert recalled == bank <> "/memories/recall"
}

pub fn personal_deletion_retries_without_exposing_a_stale_id_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let team = company_people.team_of(database, admin, own)
  let store = memory.postgres(database)
  let id = added(store, own, "gone after deletion")
  let copy = share(store, id, team)
  let seen = process.new_subject()
  let document = bank <> "/documents/" <> id
  let missing = bank <> "/documents/" <> copy
  let assert Ok(attempts) =
    actor.new(503)
    |> actor.on_message(fn(status, caller) {
      process.send(caller, status)
      actor.continue(200)
    })
    |> actor.start
  let engine =
    scripted(database, seen, [id, copy], fn(method, path) {
      case method, path {
        Delete, path if path == document ->
          process.call(attempts.data, 2000, fn(reply) { reply })
        Delete, path if path == missing -> 404
        _, _ -> 200
      }
    })
  let assert Ok(Some(_)) = memory.rebuild_index(database, engine)
  let _ = calls(seen)
  assert texts(database, engine, memory.Everywhere, "gone")
    == Ok(["gone after deletion"])
  let _ = calls(seen)

  assert memory.delete(store, own, None, record_id: id) == Ok(Nil)
  assert texts(database, engine, memory.Everywhere, "gone") == Ok([])
  let _ = calls(seen)
  let assert Error(memory.TryAgain(_)) = memory.update_index(database, engine)
  assert calls(seen) == [Call(Delete, document, "")]
  assert memory.update_index(database, engine) == Ok(memory.Updated([]))
  assert calls(seen) == [Call(Delete, document, "")]
  assert texts(database, engine, memory.Everywhere, "gone") == Ok([])
  let _ = calls(seen)

  assert memory.delete(store, own, Some(team), record_id: copy) == Ok(Nil)
  assert memory.update_index(database, engine) == Ok(memory.Updated([]))
  assert calls(seen) == [Call(Delete, missing, "")]
  assert memory.update_index(database, engine) == Ok(memory.Updated([]))
  assert calls(seen) == []
}

pub fn a_new_personal_endpoint_uses_local_recall_until_its_own_rebuild_test() -> Nil {
  use database <- support.with_database
  let store = memory.postgres(database)
  let query = support.fresh("apricot") |> string.replace("-", "")
  let removed = added(store, own, query <> " old record")
  let old_seen = process.new_subject()
  let old = scripted(database, old_seen, [removed], fn(_, _) { 200 })
  let assert Ok(Some(_)) = memory.rebuild_index(database, old)
  assert texts(database, old, memory.Everywhere, "old query")
    == Ok([query <> " old record"])
  let _ = calls(old_seen)

  assert memory.delete(store, own, None, record_id: removed) == Ok(Nil)
  let current = query <> " current record"
  let kept = added(store, own, current)
  let new_seen = process.new_subject()
  let new = scripted(database, new_seen, [kept], fn(_, _) { 200 })
  assert texts(database, new, memory.Everywhere, query) == Ok([current])
  assert memory.update_index(database, new) == Ok(memory.NeedsRebuild)
  assert calls(new_seen) == []
  assert calls(old_seen) == []

  let assert Ok(Some(_)) = memory.rebuild_index(database, new)
  let assert [Call(Delete, cleared, _), Call(Put, created, _), ..] =
    calls(new_seen)
  assert cleared == bank
  assert created == bank
  assert texts(database, new, memory.Everywhere, "unrelated wording")
    == Ok([current])
  let assert [Call(Post, recalled, _)] = calls(new_seen)
  assert recalled == bank <> "/memories/recall"
  assert calls(old_seen) == []
}
