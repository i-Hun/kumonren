//// The people of the file, their accounts in the chat and the posts that the
//// other platform answered.

import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/platform_import/file
import hub/platform_import/part.{
  type Known, type Part, type People, type Reason, type Stopped, Known, Part,
  Reason, Stopped,
}
import hub/platform_import/report.{LeftOut, Moved, Present}
import mattermost
import mattermost_imports
import people
import person_imports
import pog

pub fn people_of(
  transaction: pog.Connection,
  file: file.File,
) -> Result(#(People, Part), Stopped) {
  list.try_fold(
    part.once(file.people, fn(person) { person.id }),
    #(dict.new(), part.nothing),
    fn(done, record) {
      let #(known, so_far) = done
      let #(person, repeated) = record
      let left = fn(reason) {
        part.entry(report.People, person.id, LeftOut(reason))
      }
      case repeated {
        True -> Ok(#(known, part.join([so_far, Part([left(part.twice)], [])])))
        False -> {
          use #(found, fate, notes) <- result.map(add(transaction, person))
          #(
            dict.insert(known, person.id, found),
            part.join([
              so_far,
              Part([part.entry(report.People, person.id, fate)], notes),
            ]),
          )
        }
      }
    },
  )
}

fn add(
  transaction: pog.Connection,
  person: file.Person,
) -> Result(#(Result(Known, Reason), report.Fate, List(String)), Stopped) {
  let file.Person(id:, issuer:, subject:, name:, shut_out:) = person
  let here = fn(found: Known, fate: report.Fate, notes: List(String)) {
    Ok(#(Ok(found), fate, notes))
  }
  let left = fn(reason) { Ok(#(Error(Reason(reason)), LeftOut(reason), [])) }
  let local = people.local_user
  case issuer == local.issuer && subject == local.subject {
    True -> here(Known(local.id, False), Present, [])
    False ->
      case
        person_imports.person(transaction, issuer:, subject:, name:, shut_out:)
      {
        Ok(found) -> {
          let fate = case found.new {
            True -> Moved
            False -> Present
          }
          let notes = case shut_out && !found.shut_out {
            True -> [
              "person "
              <> part.quoted(id)
              <> " is shut out in the file and not here. If that is meant, run"
              <> " `disable "
              <> found.id
              <> "`.",
            ]
            False -> []
          }
          here(Known(found.id, shut_out || found.shut_out), fate, notes)
        }
        Error(person_imports.NotIdentified) ->
          left("its issuer or subject is empty")
        Error(person_imports.LocalIssuer) ->
          left("of the issuer `local` there is only the subject `local`")
        Error(person_imports.Refused(refusal)) ->
          Error(Stopped("people: " <> string.inspect(refusal)))
      }
  }
}

pub fn chat_links(
  transaction: pog.Connection,
  file: file.File,
  known: People,
  chats: List(mattermost.Surface),
) -> Result(Part, Stopped) {
  use entries <- result.map(
    list.try_map(file.chat_links, fn(link) {
      let entry = part.entry(report.ChatLinks, link.account, _)
      case part.person(known, link.person) {
        Error(Reason(reason)) -> Ok(entry(LeftOut(reason)))
        Ok(Known(shut_out: True, ..)) ->
          Ok(entry(LeftOut("its person is shut out")))
        Ok(Known(id:, ..)) ->
          case chat_of(link.chat, chats) {
            None -> Ok(entry(LeftOut(no_one_chat)))
            Some(chat) ->
              mattermost_imports.link(
                transaction,
                surface: chat,
                account: link.account,
                person: id,
              )
              |> result.map(fn(outcome) { entry(linked(outcome)) })
              |> result.map_error(fn(failure) {
                Stopped("chat links: " <> string.inspect(failure))
              })
          }
      }
    }),
  )
  Part(entries, [])
}

const no_one_chat =
  "it names no chat, and this installation has not exactly one: add \"chat\""

/// The chat that the entry names, or else the only one of the installation.
fn chat_of(
  named: Option(mattermost.Surface),
  chats: List(mattermost.Surface),
) -> Option(mattermost.Surface) {
  case named, chats {
    Some(chat), _ -> Some(chat)
    None, [only] -> Some(only)
    None, _ -> None
  }
}

fn linked(outcome: mattermost_imports.Outcome) -> report.Fate {
  case outcome {
    mattermost_imports.Linked -> Moved
    mattermost_imports.AlreadyLinked -> Present
    mattermost_imports.ImportedBefore ->
      LeftOut("it was imported before and has been removed since")
    mattermost_imports.AccountTaken ->
      LeftOut("another person has this account")
    mattermost_imports.PersonHasAnother ->
      LeftOut("its person has another account")
  }
}

pub fn handled_posts(
  transaction: pog.Connection,
  file: file.File,
  chats: List(mattermost.Surface),
) -> Result(Part, Stopped) {
  use entries <- result.map(
    list.try_map(file.handled_posts, fn(post) {
      let entry = part.entry(report.HandledPosts, post.post, _)
      case chat_of(post.chat, chats) {
        None -> Ok(entry(LeftOut(no_one_chat)))
        Some(chat) ->
          handled_post(mattermost.postgres(transaction, chat), post)
          |> result.map(entry)
      }
    }),
  )
  Part(entries, [])
}

fn handled_post(
  store: mattermost.Store,
  post: file.HandledPost,
) -> Result(report.Fate, Stopped) {
  let stopped = fn(failure) {
    Stopped("handled posts: " <> string.inspect(failure))
  }
  use before <- result.try(
    mattermost.is_handled(store, post.post) |> result.map_error(stopped),
  )
  case before {
    True -> Ok(Present)
    False ->
      mattermost.handled(store, post.post, post.channel, post.account)
      |> result.replace(Moved)
      |> result.map_error(stopped)
  }
}
