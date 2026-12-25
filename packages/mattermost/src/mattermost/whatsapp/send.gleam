//// Slice: one message of the bot. Within 24 hours of the last message of the
//// account it goes out. Later nothing of it does: it waits for the account to
//// write, and an approved template may say so once.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mattermost/parts
import mattermost/rest.{type Failure}
import mattermost/whatsapp/chats
import mattermost/whatsapp/web
import pog

/// WhatsApp takes 4096 characters in one message.
const part_limit = 4000

/// A template that Meta approved, without parameters.
pub type Template {
  Template(name: String, language: String)
}

pub fn send(
  db: pog.Connection,
  cloud: web.Cloud,
  template: Option(Template),
  account: String,
  message: String,
  files: List(#(String, BitArray)),
) -> Result(Nil, Failure) {
  use found <- result.try(
    chats.find(db, account) |> result.replace_error(rest.Unstored),
  )
  case found {
    None -> Error(rest.OutsideWindow)
    Some(chats.Chat(phone:, is_open:)) -> {
      let to = case phone {
        "" -> web.User(account)
        _ -> web.Phone(phone)
      }
      use <- bool.lazy_guard(!is_open, fn() {
        wait(db, cloud, template, account, to)
      })
      use _ <- result.try(
        list.try_each(messages(message), web.send_text(cloud, to, _)),
      )
      list.try_each(files, fn(file) { web.send_file(cloud, to, file.0, file.1) })
    }
  }
}

/// WhatsApp refuses an empty message.
fn messages(message: String) -> List(String) {
  parts.split(message, limit: part_limit, size: parts.units)
  |> list.filter(fn(part) { string.trim(part) != "" })
}

fn wait(
  db: pog.Connection,
  cloud: web.Cloud,
  template: Option(Template),
  account: String,
  to: web.To,
) -> Result(Nil, Failure) {
  use _ <- result.try(
    chats.hold_back(db, account) |> result.replace_error(rest.Unstored),
  )
  case template {
    None -> Error(rest.OutsideWindow)
    Some(Template(name:, language:)) -> {
      use claimed <- result.try(
        chats.claim_notice(db, account) |> result.replace_error(rest.Unstored),
      )
      use <- bool.guard(!claimed, Error(rest.OutsideWindow))
      case web.send_template(cloud, to, name, language) {
        Ok(Nil) -> Error(rest.OutsideWindow)
        Error(failure) -> {
          use _ <- result.try(
            chats.drop_notice(db, account)
            |> result.replace_error(rest.Unstored),
          )
          Error(failure)
        }
      }
    }
  }
}
