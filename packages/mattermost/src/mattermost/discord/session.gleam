//// Slice: one frame of the Gateway. What it brought is kept before the session
//// counts it as received, so a resume brings it again after a failure.

import gleam/option.{type Option, None, Some}
import gleam/result
import mattermost/discord/protocol
import mattermost/discord/receive
import mattermost/discord/web
import mattermost/ports.{type Failure}
import mattermost/rest
import pog

/// What a resume needs, and where it connects to.
pub type Resume {
  Resume(id: String, address: String)
}

/// What one connection leaves for the next. `resume` is `None` before the first
/// session and after one that cannot go on.
pub type Session {
  Session(resume: Option(Resume), sequence: Option(Int))
}

pub const new = Session(None, None)

/// What a frame asks of the connection that got it.
pub type Heard {
  Heard(
    session: Session,
    /// To send back.
    reply: Option(String),
    /// Beat this often from now on.
    beat_every_ms: Option(Int),
    /// Discord has the last beat.
    beaten: Bool,
    /// The session runs now, new or resumed.
    live: Bool,
    /// It is new, so what was written before it was not delivered.
    is_new: Bool,
    /// The connection is at its end.
    closing: Bool,
  )
}

pub type NotHeard {
  Unreadable
  NotKept(Failure)
}

/// Where the next connection goes: back to its session, or to a new one.
pub fn address(
  hosts: web.Hosts,
  token: String,
  from: Session,
) -> Result(String, rest.Failure) {
  case from.resume {
    Some(resume) -> Ok(resume.address)
    None -> web.gateway(hosts, token)
  }
}

pub fn hear(
  database: pog.Connection,
  hosts: web.Hosts,
  token: String,
  session: Session,
  frame: String,
  floor_ms floor_ms: Int,
) -> Result(Heard, NotHeard) {
  use frame <- result.try(
    protocol.read(frame) |> result.replace_error(Unreadable),
  )
  let heard = Heard(session, None, None, False, False, False, False)
  case frame {
    protocol.Hello(interval_ms:) -> {
      let opening = case session.resume, session.sequence {
        Some(resume), Some(sequence) ->
          protocol.resume(token, resume.id, sequence)
        Some(_), None | None, Some(_) | None, None -> protocol.identify(token)
      }
      Ok(Heard(..heard, reply: Some(opening), beat_every_ms: Some(interval_ms)))
    }
    protocol.Beaten -> Ok(Heard(..heard, beaten: True))
    protocol.BeatNow -> Ok(Heard(..heard, reply: Some(beat(session))))
    protocol.Reconnect -> Ok(Heard(..heard, closing: True))
    protocol.InvalidSession(resumable:) -> {
      let session = case resumable {
        True -> session
        False -> new
      }
      Ok(Heard(..heard, session:, closing: True))
    }
    protocol.Dispatched(sequence:, news:) -> {
      use _ <- result.map(
        receive.keep(database, news, floor_ms:) |> result.map_error(NotKept),
      )
      dispatched(heard, hosts, token, sequence, news)
    }
    protocol.Other -> Ok(heard)
  }
}

pub fn beat(session: Session) -> String {
  protocol.beat(session.sequence)
}

fn dispatched(
  heard: Heard,
  hosts: web.Hosts,
  token: String,
  sequence: Int,
  news: protocol.News,
) -> Heard {
  let session = Session(..heard.session, sequence: Some(sequence))
  let heard = Heard(..heard, session:)
  case news {
    protocol.Ready(session_id:, resume_url:) -> {
      // An address that is not of the Gateway gets no token: no resume then.
      let resume =
        web.trusted_gateway(hosts, resume_url)
        |> result.map(Resume(session_id, _))
        |> option.from_result
      let session = Session(..session, resume:)
      Heard(..heard, session:, live: True, is_new: True)
    }
    protocol.Resumed -> Heard(..heard, live: True)
    protocol.Posted(..)
    | protocol.Edited(..)
    | protocol.Deleted(..)
    | protocol.Nothing -> heard
    protocol.Pressed(post_id:, token: press, ..) -> {
      // The press is kept. Without this Discord only shows that it failed.
      let _ = web.answer_press(hosts, token, post_id, press)
      heard
    }
  }
}
