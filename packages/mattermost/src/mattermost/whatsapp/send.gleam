//// Slice: one message of the bot. Within 24 hours of the last message of the
//// account it goes out. Later nothing of it does: it waits for the account to
//// write, and an approved template may say so once.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mattermost/parts
import mattermost/rest.{type Failure}
import mattermost/whatsapp/chats
import mattermost/whatsapp/web
import pog

/// WhatsApp takes 4096 characters in one message.
const part_limit = 4000

pub fn text(
  database: pog.Connection,
  cloud: web.Cloud,
) -> fn(String, String, List(#(String, String))) -> Result(Nil, Failure) {
  fn(account, message, buttons) {
    use to <- result.try(open(database, cloud, account))
    use _ <- result.map(
      list.try_each(messages(message), web.send_text(cloud, to, _)),
    )
    use <- bool.guard(buttons == [], Nil)
    // The text is there and says what to write, so without the buttons nothing
    // is missing, and an error would bring the text again.
    let _ = web.send_buttons(cloud, to, buttons)
    Nil
  }
}

pub fn file(
  database: pog.Connection,
  cloud: web.Cloud,
) -> fn(String, String, BitArray) -> Result(Nil, Failure) {
  fn(account, name, content) {
    use to <- result.try(open(database, cloud, account))
    web.send_file(cloud, to, name, content)
  }
}

/// Where to write to the account, while it can be written to.
fn open(
  database: pog.Connection,
  cloud: web.Cloud,
  account: String,
) -> Result(web.To, Failure) {
  use found <- result.try(
    chats.find(database, account) |> result.replace_error(rest.Unstored),
  )
  case found {
    None -> Error(rest.OutsideWindow)
    Some(chats.Chat(phone:, is_open:)) -> {
      let to = case phone {
        "" -> web.User(account)
        _ -> web.Phone(phone)
      }
      use <- bool.lazy_guard(!is_open, fn() {
        wait(database, cloud, account, to)
      })
      Ok(to)
    }
  }
}

/// WhatsApp refuses an empty message.
pub fn messages(message: String) -> List(String) {
  parts.split(message, limit: part_limit, size: parts.units)
  |> list.filter(fn(part) { string.trim(part) != "" })
}

fn wait(
  database: pog.Connection,
  cloud: web.Cloud,
  account: String,
  to: web.To,
) -> Result(a, Failure) {
  use _ <- result.try(
    chats.hold_back(database, account) |> result.replace_error(rest.Unstored),
  )
  case cloud.template {
    None -> Error(rest.OutsideWindow)
    Some(template) -> {
      use claimed <- result.try(
        chats.claim_notice(database, account)
        |> result.replace_error(rest.Unstored),
      )
      use <- bool.guard(!claimed, Error(rest.OutsideWindow))
      // One attempt for one silence: the bot passes every two seconds, and a
      // template that Meta refuses would be sent to it each time.
      let #(name, language) = template(account)
      use _ <- result.try(web.send_template(cloud, to, name, language))
      Error(rest.OutsideWindow)
    }
  }
}
