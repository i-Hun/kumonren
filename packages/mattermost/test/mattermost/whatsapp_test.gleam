import gleam/bit_array
import gleam/crypto
import gleam/string
import mattermost/whatsapp/receive
import mattermost/whatsapp/update

fn read(value: String) -> List(update.News) {
  let body =
    "{\"entry\":[{\"changes\":[{\"value\":{\"metadata\":{\"phone_number_id\":\"7\"},"
    <> value
    <> "}}]}]}"
  let assert Ok(news) = update.read(<<body:utf8>>, "7")
  news
}

fn message(more: String) -> String {
  "\"messages\":[{\"id\":\"wamid.A+/=\",\"from\":\"4930\",\"timestamp\":\"100\","
  <> more
  <> "}]"
}

pub fn a_message_is_read_with_a_key_that_a_request_takes_test() -> Nil {
  let assert [update.Written(post_id, "US.1", "4930", "hello", [], 100_000)] =
    read(message(
      "\"from_user_id\":\"US.1\",\"type\":\"text\",\"text\":{\"body\":\"hel\\u0000lo\"}",
    ))
  assert string.length(post_id) <= 61
  assert string.starts_with(post_id, "wa-")
  assert !string.contains(post_id, "+")
  // Without an id of the account its number stands for it.
  let assert [update.Written(_, "4930", "4930", "see", [file], _)] =
    read(message(
      "\"type\":\"document\",\"document\":{\"id\":\"9\",\"filename\":\"a.txt\",\"caption\":\"see\"}",
    ))
  assert file == update.File("9", "a.txt")
  let assert [update.Written(_, _, _, "", [voice], _)] =
    read(message(
      "\"type\":\"audio\",\"audio\":{\"id\":\"9\",\"mime_type\":\"audio/ogg; codecs=opus\"}",
    ))
  assert voice == update.File("9", "audio.ogg")
  // A place has nothing to read, and the bot says so.
  let assert [update.Written(_, _, _, "", [], _)] =
    read(message("\"type\":\"location\",\"location\":{}"))
  Nil
}

pub fn groups_reactions_and_what_cannot_be_read_are_not_taken_test() -> Nil {
  assert read(message(
      "\"group_id\":\"g\",\"type\":\"text\",\"text\":{\"body\":\"x\"}",
    ))
    == [update.Nothing]
  assert read(message("\"type\":\"reaction\",\"reaction\":{}"))
    == [update.Nothing]
  assert read(message("\"type\":\"text\"")) == [update.Nothing]
  assert read("\"messages\":[{\"odd\":1}]") == [update.Nothing]
  let other =
    "{\"entry\":[{\"changes\":[{\"value\":{\"metadata\":{\"phone_number_id\":\"8\"},"
    <> message("\"type\":\"text\",\"text\":{\"body\":\"x\"}")
    <> "}}]}]}"
  assert update.read(<<other:utf8>>, "7") == Ok([])
}

pub fn a_message_that_was_not_delivered_is_read_test() -> Nil {
  assert read(
      "\"statuses\":[{\"status\":\"failed\",\"recipient_id\":\"4930\",\"errors\":[{\"code\":131047}]},"
      <> "{\"status\":\"delivered\",\"recipient_id\":\"4930\"}]",
    )
    == [update.Failed("", "4930", 131_047), update.Nothing]
}

pub fn only_the_signature_of_the_app_over_these_bytes_counts_test() -> Nil {
  let body = <<"{\"entry\":[]}":utf8>>
  let digest =
    crypto.hmac(body, crypto.Sha256, <<"secret":utf8>>)
    |> bit_array.base16_encode
    |> string.lowercase
  assert receive.signed("secret", body, "sha256=" <> digest)
  assert !receive.signed("other", body, "sha256=" <> digest)
  assert !receive.signed("secret", <<"{}":utf8>>, "sha256=" <> digest)
  assert !receive.signed("secret", body, digest)
}
