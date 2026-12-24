//// The one stylesheet of the pages, served by the hub itself.

import wisp.{type Response}

const css =
  "body { font: 16px/1.5 system-ui, sans-serif; margin: 0; }
main { max-width: 46rem; margin: 0 auto; padding: 1rem; }
article { border-top: 1px solid #ccc; padding: 0.5rem 0; }
h2 { font-size: 1.1rem; overflow-wrap: anywhere; }
pre { background: #f4f4f4; padding: 0.5rem; white-space: pre-wrap; overflow-wrap: anywhere; }
li { margin-bottom: 0.5rem; }
input { font: inherit; max-width: 100%; }
textarea { font: inherit; font-family: monospace; width: 100%; box-sizing: border-box; }
button { font: inherit; padding: 0.2rem 0.8rem; }
form { margin: 0.75rem 0; }
label + button { margin-left: 0.5rem; }
"

pub fn sheet() -> Response {
  wisp.ok()
  |> wisp.set_header("content-type", "text/css; charset=utf-8")
  |> wisp.string_body(css)
}
