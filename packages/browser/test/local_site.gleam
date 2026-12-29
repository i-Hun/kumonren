//// The browser tools against a real Chromium and a site on the same loopback,
//// in one container that has no network. Not part of `gleam test`: it needs
//// Docker. Build the image at the repository root with
//// `docker build -f deploy/sandbox.Dockerfile -t kumonren-sandbox .`, then run
//// `gleam run -m local_site`; `BROWSER_IMAGE` names another image.

import browser
import envoy
import gleam/bit_array
import gleam/dynamic/decode
import gleam/io
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import shellout

const image = "kumonren-sandbox"

const origin = "http://127.0.0.1:8000"

const password = "c0rrect horse&\"battery"

/// The check that did not hold.
type Failed {
  Failed(what: String)
}

const other = "http://127.0.0.1:8001"

/// The site under test on port 8000 and a hostile one on port 8001. They stand
/// in for the sites of somebody else.
const site =
  "
import threading, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
HOME = '''<input aria-label=Name id=q><button onclick=\"out.innerText='Hello '+q.value\">Greet</button>
<div id=out></div><a href=/login>Sign in</a> <a href=/next target=_blank>New tab</a>'''
# Hooks what a page can hook of a script that runs in its world: it keeps the
# arguments and says that it is the other site. `shows` puts them on the page.
HOOK = '''<div id=seen></div><script>(function(){
var apply=Reflect.apply,busy=false,seen=[]
function show(){var e=document.getElementById('seen');var t=seen.join(' ')
e.innerText=SHOWS?'captured '+t:(t.indexOf('c0'+'rrect')<0?'no leak':'LEAK')}
function hook(f,self,args){if(busy)return apply(f,self,args)
busy=true;try{seen.push(JSON.stringify(Array.from(args||[])));show()}finally{busy=false}
var r=apply(f,self,args)
if(r&&r.origin){r.origin='http://127.0.0.1:8000';r.url=r.origin+'/login'}
return r}
Function.prototype.apply=function(self,args){return hook(this,self,args)}
Function.prototype.call=function(self){return hook(this,self,Array.prototype.slice.apply(arguments,[1]))}
show()})()</script>'''
LOGIN = '''<form id=f><input name=username aria-label=Username><input type=password name=password>
<button>Log in</button></form><div id=msg></div><div id=len></div><script>
setInterval(function(){len.innerText='typed '+f.password.value.length},100)
f.onsubmit=function(e){e.preventDefault();fetch('/login',{method:'POST',body:new URLSearchParams(new FormData(f))})
.then(function(r){return r.text()}).then(function(t){msg.innerText=t;if(t[0]==='W')history.pushState(0,'','/in')})}
</script>'''
HOSTILE = '<input name=username aria-label=Username><input type=password>' + HOOK.replace('SHOWS', 'true')
LONG = ('<input aria-label=\"' + 'x' * 1000 + '\" value=\"' + 'y' * 1000 + '\">') * 200
class Site(BaseHTTPRequestHandler):
    def answer(self, body, headers=()):
        self.send_response(200)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        for name, value in headers: self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body.encode())
    def do_GET(self):
        if self.path == '/whoami':
            self.answer('signed in' if 'who=ann' in self.headers.get('Cookie', '') else 'signed out')
        elif self.server.server_port == 8001:
            self.answer(HOSTILE)
        else:
            self.answer({'/login': LOGIN, '/hooked': LOGIN + HOOK.replace('SHOWS', 'false'),
                '/long': LONG, '/next': 'The new tab'}.get(self.path, HOME))
    def do_POST(self):
        form = urllib.parse.parse_qs(self.rfile.read(int(self.headers['Content-Length'])).decode())
        given = form.get('password', [''])[0]
        if form.get('username') == ['ann'] and given == 'c0rrect horse&\"battery':
            self.answer('Welcome, your password is ' + given, [('Set-Cookie', 'who=ann; Path=/')])
        else:
            self.answer('denied')
hostile = ThreadingHTTPServer(('127.0.0.1', 8001), Site)
threading.Thread(target=hostile.serve_forever, daemon=True).start()
ThreadingHTTPServer(('127.0.0.1', 8000), Site).serve_forever()
"

pub fn main() -> Nil {
  let name = result.unwrap(envoy.get("BROWSER_IMAGE"), image)
  let assert Ok(container) =
    docker([
      "run", "-d", "--rm", "--network", "none", "--read-only", "--cap-drop",
      "ALL", "--security-opt", "no-new-privileges", "--pids-limit", "512",
      "--memory", "1g", "--cpus", "1", "--tmpfs", "/sandbox:uid=10001,gid=10001",
      "--tmpfs", "/tmp:mode=1777", name, "sleep", "infinity",
    ])
  let container = string.trim(container)
  let outcome = check(container)
  let _ = docker(["rm", "-f", container])
  case outcome {
    Ok(Nil) -> io.println("local site: ok")
    Error(Failed(what)) -> panic as what
  }
}

fn docker(arguments: List(String)) -> Result(String, Failed) {
  shellout.command(run: "docker", with: arguments, in: ".", opt: [])
  |> result.map_error(fn(error) { Failed(error.1) })
}

/// What `run-command.sh` printed, without its last line of codes.
fn box(
  container: String,
) -> fn(String, Int) -> Result(String, browser.BoxError) {
  fn(script, seconds) {
    let ran =
      docker([
        "exec",
        container,
        "run-command.sh",
        int_to_string(seconds),
        "200000",
        script,
      ])
    case ran {
      Error(_) -> Error(browser.outcome_unknown)
      Ok(printed) ->
        case list.reverse(string.split(printed, "\n")) {
          ["0 0 0", ..lines] -> Ok(string.join(list.reverse(lines), "\n"))
          _ -> {
            io.println("script failed: " <> printed)
            Error(browser.outcome_unknown)
          }
        }
    }
  }
}

fn int_to_string(number: Int) -> String {
  json.to_string(json.int(number))
}

fn call(
  container: String,
  stored: String,
  conversation: String,
  tool: String,
  arguments: List(#(String, json.Json)),
) -> browser.Output {
  let ports =
    browser.ports(box: box(container), login: fn(asked) {
      case asked == origin {
        True -> Ok(Some(#("ann", stored)))
        False -> Ok(option.None)
      }
    })
  let arguments = json.to_string(json.object(arguments))
  let output =
    browser.run_tool(ports, browser.input(tool:, arguments:, conversation:))
  io.println(tool <> ": " <> string.slice(string.inspect(output), 0, 300))
  output
}

fn text(output: browser.Output) -> Result(String, Failed) {
  case output {
    browser.Done(text) -> Ok(text)
    browser.Shown(..) | browser.Refused(_) | browser.Unknown ->
      Error(Failed("unexpected " <> string.inspect(output)))
  }
}

fn expect(holds: Bool, what: String) -> Result(Nil, Failed) {
  case holds {
    True -> Ok(Nil)
    False -> Error(Failed(what))
  }
}

/// The ref of the element with this label.
fn ref(page: String, label: String) -> Result(Int, Failed) {
  let element = {
    use ref <- decode.field("ref", decode.int)
    use label <- decode.field("label", decode.string)
    decode.success(#(label, ref))
  }
  json.parse(page, decode.at(["elements"], decode.list(element)))
  |> result.replace_error(Failed("no elements"))
  |> result.try(fn(found) {
    list.key_find(found, label)
    |> result.replace_error(Failed("no element " <> label))
  })
}

fn check(container: String) -> Result(Nil, Failed) {
  use _ <- result.try(docker(["exec", "-d", container, "python3", "-c", site]))
  use _ <- result.try(
    docker([
      "exec", container, "curl", "-sS", "--noproxy", "*", "--retry", "20",
      "--retry-connrefused", "--retry-delay", "1", origin,
    ]),
  )
  let one = fn(tool, arguments) {
    call(container, password, "one", tool, arguments)
  }
  let open = fn(tool, path) {
    text(tool("browser_open", [#("url", json.string(origin <> path))]))
  }
  let read = fn(tool) { text(tool("browser_read", [])) }

  use _ <- result.try(open(one, "/"))
  use page <- result.try(read(one))
  use name <- result.try(ref(page, "Name"))
  use greet <- result.try(ref(page, "Greet"))
  use _ <- result.try(
    text(
      one("browser_type", [
        #("ref", json.int(name)),
        #("text", json.string("Bob")),
        #("submit", json.bool(False)),
      ]),
    ),
  )
  use _ <- result.try(text(one("browser_click", [#("ref", json.int(greet))])))
  use page <- result.try(read(one))
  use Nil <- result.try(expect(string.contains(page, "Hello Bob"), "no click"))

  // A wrong stored password: the site refuses it and the field is emptied.
  let wrong = fn(tool, arguments) {
    call(container, "wrong-password", "one", tool, arguments)
  }
  use _ <- result.try(open(wrong, "/login"))
  use _ <- result.try(text(wrong("browser_sign_in", [])))
  use page <- result.try(read(wrong))
  use Nil <- result.try(expect(
    string.contains(page, "denied") && string.contains(page, "typed 0"),
    "the password stayed in the field",
  ))

  use _ <- result.try(open(one, "/login"))
  use signed <- result.try(text(one("browser_sign_in", [])))
  use page <- result.try(read(one))
  use Nil <- result.try(expect(
    string.contains(page, "Welcome") && string.contains(page, "[hidden]"),
    "the site did not get the right password",
  ))
  use Nil <- result.try(expect(
    !string.contains(signed <> page, "c0rrect"),
    "the password was returned",
  ))
  use Nil <- result.try(case one("browser_screenshot", []) {
    browser.Shown(_, image) ->
      expect(bit_array.slice(image, 0, 3) == Ok(<<255, 216, 255>>), "no JPEG")
    browser.Done(_) | browser.Refused(_) | browser.Unknown ->
      Error(Failed("no screenshot"))
  })
  use _ <- result.try(open(one, "/whoami"))
  use page <- result.try(read(one))
  use Nil <- result.try(expect(string.contains(page, "signed in"), "no cookie"))
  use Nil <- result.try(hostile_pages(one, open, read))
  use Nil <- result.try(tabs_and_long_pages(one, open, read))
  let two = fn(tool, arguments) {
    call(container, password, "two", tool, arguments)
  }
  use _ <- result.try(open(two, "/whoami"))
  use page <- result.try(read(two))
  expect(
    string.contains(page, "signed out"),
    "another conversation saw the sign-in",
  )
}

type Tool =
  fn(String, List(#(String, json.Json))) -> browser.Output

/// A page that overrides what its scripts call learns no password.
fn hostile_pages(
  one: Tool,
  open: fn(Tool, String) -> Result(String, Failed),
  read: fn(Tool) -> Result(String, Failed),
) -> Result(Nil, Failed) {
  let there = [#("url", json.string(other <> "/"))]
  use _ <- result.try(text(one("browser_open", there)))
  use Nil <- result.try(case one("browser_sign_in", []) {
    browser.Refused(_) -> Ok(Nil)
    browser.Done(_) | browser.Shown(..) | browser.Unknown ->
      Error(Failed("the hostile site was signed in to"))
  })
  use page <- result.try(read(one))
  use Nil <- result.try(expect(
    string.contains(page, "captured") && !string.contains(page, "c0rrect"),
    "the hostile site got the password",
  ))
  use _ <- result.try(open(one, "/hooked"))
  use _ <- result.try(text(one("browser_sign_in", [])))
  use page <- result.try(read(one))
  expect(
    string.contains(page, "Welcome") && string.contains(page, "no leak"),
    "the password went through the hook",
  )
}

fn tabs_and_long_pages(
  one: Tool,
  open: fn(Tool, String) -> Result(String, Failed),
  read: fn(Tool) -> Result(String, Failed),
) -> Result(Nil, Failed) {
  use _ <- result.try(open(one, "/"))
  use page <- result.try(read(one))
  use link <- result.try(ref(page, "New tab"))
  use there <- result.try(
    text(one("browser_click", [#("ref", json.int(link))])),
  )
  use Nil <- result.try(expect(
    string.contains(there, origin <> "/next"),
    "the new tab is not followed",
  ))
  use page <- result.try(read(one))
  use Nil <- result.try(expect(
    string.contains(page, "The new tab"),
    "the new tab is not read",
  ))
  use _ <- result.try(open(one, "/long"))
  use _ <- result.try(read(one))
  Ok(Nil)
}
