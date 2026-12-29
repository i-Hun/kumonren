import gleam/list
import gleam/string
import gleeunit
import mattermost
import mattermost_command

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn commands_are_two_words_and_all_else_is_a_message_test() -> Nil {
  assert mattermost.command("LINK AbC1") == mattermost.Link("AbC1")
  assert mattermost.command("  approve send:ab  ")
    == mattermost.Approve("send:ab")
  assert mattermost.command("Deny send:ab") == mattermost.Deny("send:ab")
  assert mattermost.command(" Undo ")
    == mattermost.Word(mattermost_command.Undo)
  assert mattermost.command("retry it") == mattermost.Message
  assert mattermost.command("approve the new budget") == mattermost.Message
  assert mattermost.command("link") == mattermost.Message
}

pub fn only_the_other_half_of_a_channel_with_the_bot_is_a_partner_test() -> Nil {
  assert mattermost.partner("bot__ann", bot: "bot") == Ok("ann")
  assert mattermost.partner("ann__bot", bot: "bot") == Ok("ann")
  assert mattermost.partner("ann__bob", bot: "bot")
    == Error(mattermost.NoPartner("ann__bob"))
  assert mattermost.partner("bot__bot", bot: "bot")
    == Error(mattermost.NoPartner("bot__bot"))
  assert mattermost.partner("town-square", bot: "bot")
    == Error(mattermost.NoPartner("town-square"))
}

pub fn a_long_message_is_cut_with_a_note_test() -> Nil {
  let short = string.repeat("a", 16_000)
  assert mattermost.limit(short, "truncated") == short
  let cut = mattermost.limit(short <> "b", "truncated")
  assert list.length(string.to_utf_codepoints(cut)) == 16_000
  assert string.ends_with(cut, "(truncated)")
  let russian = mattermost.limit(short <> "б", "сокращено")
  assert list.length(string.to_utf_codepoints(russian)) == 16_000
  assert string.ends_with(russian, "(сокращено)")
}

pub fn a_code_block_cannot_be_closed_from_inside_test() -> Nil {
  assert mattermost.code_block(mattermost.on_mattermost, "a") == "```\na\n```"
  assert mattermost.code_block(mattermost.on_mattermost, "````x")
    == "`````\n````x\n`````"
}
