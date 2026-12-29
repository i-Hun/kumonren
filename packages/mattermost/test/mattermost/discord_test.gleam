import gleam/list
import gleam/string
import mattermost/discord/protocol
import mattermost/discord/text
import mattermost/discord/web
import mattermost/surface

pub fn a_text_has_no_link_with_another_name_outside_of_blocks_test() -> Nil {
  let block = surface.code_block(surface.Discord, "[a](https://b.example)")
  let message = "[a](https://b.example)\n" <> block
  assert text.messages(message) == ["[a]\u{200B}(https://b.example)\n" <> block]
}

pub fn no_three_backticks_end_a_block_early_test() -> Nil {
  let block = surface.code_block(surface.Discord, "a ``` <@1> ``` b")
  let inside = block |> string.drop_start(4) |> string.drop_end(4)
  assert !string.contains(inside, "```")
}

pub fn a_long_text_is_several_messages_and_each_closes_its_block_test() -> Nil {
  let long = string.repeat("line of text 😀\n", 400)
  let parts = text.messages(surface.code_block(surface.Discord, long))
  assert list.length(parts) > 1
  use part <- list.each(parts)
  assert string.length(part) <= 2000
  assert string.starts_with(part, "```\n")
  assert string.ends_with(part, "\n```")
}

pub fn an_empty_text_is_no_message_test() -> Nil {
  assert text.messages("") == []
}

pub fn only_the_gateway_of_discord_gets_the_token_test() -> Nil {
  let trusted = web.trusted_gateway(web.discord, _)
  let assert Ok(_) = trusted("wss://gateway.discord.gg")
  let assert Ok(_) = trusted("wss://gateway-us-east1-b.discord.gg/?v=10")
  use address <- list.each([
    "ws://gateway.discord.gg",
    "wss://discord.gg.example.com",
    "wss://evildiscord.gg",
    "wss://a@gateway.discord.gg",
    "https://gateway.discord.gg",
  ])
  let assert Error(_) = trusted(address)
}

pub fn a_frame_of_another_shape_is_nothing_test() -> Nil {
  let frame = "{\"op\":0,\"s\":3,\"t\":\"MESSAGE_CREATE\",\"d\":{\"id\":1}}"
  assert protocol.read(frame) == Ok(protocol.Dispatched(3, protocol.Nothing))
  assert protocol.read("{\"op\":42}") == Ok(protocol.Other)
}
