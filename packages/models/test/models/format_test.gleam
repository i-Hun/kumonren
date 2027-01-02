import gleam/list
import gleam/option.{None, Some}
import models/complete/format
import models/complete/kept
import models/input

pub fn the_address_or_the_setting_names_the_format_test() -> Nil {
  let openai = "https://api.openai.com/v1"
  use #(name, url, wanted) <- list.each([
    #("", openai, Some(format.Responses)),
    #("", "https://API.anthropic.com/v1", Some(format.Messages)),
    #("", "http://localhost:11434/v1", Some(format.Chat)),
    #("", "https://api.openai.com.evil.example/v1", Some(format.Chat)),
    #("chat", openai, Some(format.Chat)),
    #("anthropic", "http://gateway:4000/v1", Some(format.Messages)),
    #("responses", "http://gateway:4000/v1", Some(format.Responses)),
    #("openai", openai, None),
  ])
  assert format.named(name, url) == wanted
}

pub fn a_reply_without_reasoning_keeps_nothing_test() -> Nil {
  let call = kept.Called(input.ToolCall("1", "a", "{}"))
  let before = kept.Before("digest", "")
  assert kept.write(before, [kept.Wrote("x", ""), call]) == ""
  assert !kept.is_kept("I think: kept:1:")
  assert kept.is_kept(kept.write(before, [kept.Wrote("x", "commentary")]))
}
