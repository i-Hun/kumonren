//// The Lease of Kubernetes by which several launchers agree on the one that
//// works, and the label by which the Service finds that one.

import gleam/bool
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import sandbox/kubernetes/api.{type Answer, type Api}

/// Of the pod of the launcher that works.
pub const label = "kumonren.dev/active"

/// `version` changes with every write, `holder` is empty after a release.
pub type Seen {
  Seen(version: String, holder: String)
}

/// Not done, or nobody knows. The next look tells.
pub type Unclear {
  Unclear
}

/// What the election needs of the cluster.
pub type Cluster {
  Cluster(
    /// `None` when there is no lease yet.
    read: fn() -> Result(Option(Seen), Unclear),
    /// Writes the holder over what was seen. An error too when somebody else
    /// wrote meanwhile.
    write: fn(Option(Seen), String) -> Result(Seen, Unclear),
    /// Gives the label to a pod or takes it away. A pod that is gone has none.
    mark: fn(String, Bool) -> Result(Nil, Unclear),
  )
}

/// `now` is the time as RFC 3339 with microseconds. It only makes each write
/// differ: nobody compares the clocks of two nodes.
pub fn cluster(
  api: Api,
  name: String,
  seconds: Int,
  now: fn() -> String,
) -> Cluster {
  Cluster(
    read: fn() {
      let answer = api.read_lease(api, name)
      case status(answer) {
        Ok(404) -> Ok(None)
        Ok(_) | Error(_) -> seen(answer, 200) |> result.map(Some)
      }
    },
    write: fn(before, holder) {
      let object = object(name, before, holder, seconds, now())
      case before {
        None -> api.create_lease(api, object) |> seen(201)
        Some(_) -> api.replace_lease(api, name, object) |> seen(200)
      }
    },
    mark: fn(pod, active) {
      let value = case active {
        True -> json.string("true")
        False -> json.null()
      }
      let labels = json.object([#(label, value)])
      let change =
        json.object([#("metadata", json.object([#("labels", labels)]))])
      case status(api.change(api, "pods/" <> pod, change)) {
        Ok(200) -> Ok(Nil)
        Ok(404) if !active -> Ok(Nil)
        Ok(_) | Error(_) -> Error(Unclear)
      }
    },
  )
}

pub fn object(
  name: String,
  before: Option(Seen),
  holder: String,
  seconds: Int,
  now: String,
) -> Json {
  let version = case before {
    Some(Seen(version:, ..)) -> [#("resourceVersion", json.string(version))]
    None -> []
  }
  json.object([
    #("apiVersion", json.string("coordination.k8s.io/v1")),
    #("kind", json.string("Lease")),
    #("metadata", json.object([#("name", json.string(name)), ..version])),
    #(
      "spec",
      json.object([
        #("holderIdentity", json.string(holder)),
        #("leaseDurationSeconds", json.int(seconds)),
        #("renewTime", json.string(now)),
      ]),
    ),
  ])
}

fn seen(
  answer: Result(Answer, api.Failure),
  status: Int,
) -> Result(Seen, Unclear) {
  let decoder = {
    use version <- decode.subfield(
      ["metadata", "resourceVersion"],
      decode.string,
    )
    // Kubernetes leaves out an empty holder.
    use holder <- decode.then(decode.optionally_at(
      ["spec", "holderIdentity"],
      "",
      decode.string,
    ))
    decode.success(Seen(version:, holder:))
  }
  use answer <- result.try(answer |> result.replace_error(Unclear))
  use <- bool.guard(answer.status != status, Error(Unclear))
  json.parse(answer.body, decoder) |> result.replace_error(Unclear)
}

fn status(answer: Result(Answer, api.Failure)) -> Result(Int, api.Failure) {
  use answer <- result.map(answer)
  answer.status
}
