//// The shell scripts that drive Chromium through ChromeDriver on the loopback
//// of the browser sandbox. Every value travels as base64, so that no argument
//// can become shell code. The first line names the script.

import browser/page_scripts
import gleam/bit_array
import gleam/json.{type Json}

pub fn open(conversation: String, url: String) -> String {
  script("open", conversation, "
answer url " <> encoded(json.object([#("url", json.string(url))])) <> "
" <> where_step())
}

pub fn where(conversation: String) -> String {
  script("where", conversation, where_step())
}

pub fn read(conversation: String) -> String {
  script("read", conversation, "
page " <> expression(page_scripts.read, []) <> "
")
}

/// `ref` 0 is the page itself.
pub fn describe(conversation: String, ref: Int) -> String {
  script("describe", conversation, "
page " <> expression(page_scripts.describe, [json.int(ref)]) <> "
")
}

pub fn click(conversation: String, ref: Int, origin: String) -> String {
  let arguments = [json.int(ref), json.string(origin)]
  script("click", conversation, act(expression(page_scripts.click, arguments)))
}

pub fn type_text(
  conversation: String,
  ref: Int,
  text: String,
  submit: Bool,
  origin: String,
) -> String {
  let arguments = [
    json.int(ref),
    json.string(text),
    json.bool(submit),
    json.string(origin),
  ]
  script(
    "type",
    conversation,
    act(expression(page_scripts.type_text, arguments)),
  )
}

pub fn sign_in(
  conversation: String,
  origin: String,
  username: String,
  password: String,
) -> String {
  let arguments = [
    json.string(origin),
    json.string(username),
    json.string(password),
  ]
  script("sign_in", conversation, "
isolated " <> expression(page_scripts.sign_in, arguments) <> "
filled=$(printf %s \"$got\" | jq -c .value.filled)
settle
empty
isolated " <> expression(page_scripts.where, []) <> "
printf %s \"$got\" | jq -c --argjson filled \"$filled\" '.value + {filled: $filled}'
")
}

/// Prints the JPEG in base64 and nothing else.
pub fn screenshot(conversation: String) -> String {
  script("screenshot", conversation, "
shot() { send goog/cdp/execute \"$1\" | jq -r '.value.data // empty'; }
data=$(shot " <> capture(60) <> ")
[ ${#data} -lt 190000 ] || data=$(shot " <> capture(20) <> ")
if [ -n \"$data\" ] && [ ${#data} -lt 199000 ]; then printf %s \"$data\"
else echo '{\"error\":\"no screenshot of this page\"}'; fi
")
}

/// A step that answers, then changes the page in a moment. The page may open
/// a tab: the browser goes on in the newest one.
fn act(body: String) -> String {
  "
before=$(handles)
isolated " <> body <> "
sleep 1
newest \"$before\"
settle
" <> where_step()
}

fn where_step() -> String {
  "
page " <> expression(page_scripts.where, []) <> "
"
}

fn capture(quality: Int) -> String {
  encoded(
    json.object([
      #("cmd", json.string("Page.captureScreenshot")),
      #(
        "params",
        json.object([
          #("format", json.string("jpeg")),
          #("quality", json.int(quality)),
        ]),
      ),
    ]),
  )
}

/// The script as one expression that holds its arguments.
fn expression(source: String, arguments: List(Json)) -> String {
  let arguments = json.to_string(json.preprocessed_array(arguments))
  let text = "(function () {" <> source <> "}).apply(null, " <> arguments <> ")"
  bit_array.base64_encode(<<text:utf8>>, True)
}

fn encoded(value: Json) -> String {
  bit_array.base64_encode(<<json.to_string(value):utf8>>, True)
}

fn script(name: String, conversation: String, body: String) -> String {
  "# " <> name <> "
key=" <> bit_array.base64_encode(<<conversation:utf8>>, True) <> "
" <> prelude() <> "
empty
" <> body
}

/// Starts ChromeDriver when it does not answer, and a new browser for another
/// conversation: a signed-in state never crosses conversations. One script at a
/// time holds the lock. `run-command.sh` reads the output through fd 3.
fn prelude() -> String {
  "
dir=/tmp/kumonren-browser
base=http://127.0.0.1:9515
mkdir -p $dir
exec 9>$dir/lock
flock 9
wd() { curl -s --noproxy '*' --max-time 40 -H 'Content-Type: application/json' \"$@\"; }
fail() { jq -nc --arg error \"$1\" '{error: $error}'; exit 0; }
if ! wd $base/status >/dev/null; then
  setsid chromedriver --port=9515 </dev/null >$dir/log 2>&1 3>&- 9>&- &
  for _ in $(seq 50); do wd $base/status >/dev/null && break; sleep 0.1; done
fi
sid=$(cat $dir/session 2>/dev/null)
handles() { wd \"$base/session/$sid/window/handles\" | jq -c '.value | if type == \"array\" then . else [] end'; }
switch() { wd --data-binary \"$(jq -nc --arg handle \"$1\" '{handle: $handle}')\" \"$base/session/$sid/window\" >/dev/null; }
# The newest tab that is not among `$1`.
newest() {
  handle=$(handles | jq -r --argjson before \"$1\" '(. - $before) | last // empty')
  [ -z \"$handle\" ] || switch \"$handle\"
}
# A tab that closed itself leaves the others signed in.
if [ -n \"$sid\" ] && ! wd \"$base/session/$sid/url\" | jq -e '.value | type == \"string\"' >/dev/null 2>&1; then
  newest '[]'
fi
if [ \"$(cat $dir/key 2>/dev/null)\" != \"$key\" ] || ! wd \"$base/session/$sid/url\" | jq -e '.value | type == \"string\"' >/dev/null 2>&1; then
  [ -z \"$sid\" ] || wd -X DELETE \"$base/session/$sid\" >/dev/null
  rm -f $dir/key $dir/session
  # In Docker the proxy of the sandbox answers HTTPS under an authority of its
  # own, which Chromium does not take from the files that curl reads.
  ca=/run/openshell-supervisor-ca/material/ca.crt
  pin=''
  [ ! -r $ca ] || pin=$(openssl x509 -in $ca -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64)
  sid=$(jq -nc --arg pin \"$pin\" --arg proxy \"${HTTPS_PROXY:-${https_proxy:-}}\" '{capabilities: {alwaysMatch: {
      browserName: \"chrome\",
      unhandledPromptBehavior: \"dismiss\",
      timeouts: {pageLoad: 30000, script: 10000},
      \"goog:chromeOptions\": {binary: \"/usr/bin/chromium\", args: ([\"--headless\", \"--no-sandbox\",
        \"--no-zygote\", \"--remote-debugging-pipe\",
        \"--disable-dev-shm-usage\", \"--disable-background-networking\", \"--window-size=1024,700\"]
        + (if $pin == \"\" then [] else [\"--ignore-certificate-errors-spki-list=\" + $pin] end)
        + (if $proxy == \"\" then [] else [\"--proxy-server=\" + $proxy] end))}}}}' |
    wd --data-binary @- $base/session | jq -r '.value.sessionId // empty')
  [ -n \"$sid\" ] || fail 'the browser did not start'
  printf %s \"$sid\" >$dir/session
  printf %s \"$key\" >$dir/key
fi
send() { printf %s \"$2\" | base64 -d | wd --data-binary @- \"$base/session/$sid/$1\"; }
cdp() { jq -c \"$@\" | wd --data-binary @- \"$base/session/$sid/goog/cdp/execute\"; }
# Runs a page script where the page cannot touch it: in a new isolated world,
# which shares the document and nothing of JavaScript. WebDriver's own script
# command runs in the world of the page, which could read every argument.
evaluate() {
  frame=$(cdp -n '{cmd: \"Page.getFrameTree\", params: {}}' | jq -r '.value.frameTree.frame.id // empty')
  world=$(cdp -n --arg frame \"$frame\" '{cmd: \"Page.createIsolatedWorld\", params: {frameId: $frame, worldName: \"kumonren\"}}' | jq -r '.value.executionContextId // empty')
  [ -n \"$world\" ] || return 1
  printf %s \"$1\" | base64 -d | cdp -Rs --argjson world \"$world\" '{cmd: \"Runtime.evaluate\", params: {contextId: $world, expression: ., returnByValue: true, awaitPromise: true, timeout: 10000}}'
}
# Keeps the answer in `got`, and ends the script with its error or that of the
# page script. Never call it in a subshell.
keep() {
  got=$1
  [ -n \"$got\" ] || exit 1
  message=$(printf %s \"$got\" | jq -r '.value | if type == \"object\" and has(\"error\") then (.message // .error | split(\"\\n\")[0]) else empty end') || exit 1
  [ -z \"$message\" ] || fail \"$message\"
}
answer() { keep \"$(send \"$1\" \"$2\")\"; }
isolated() {
  keep \"$(evaluate \"$1\" | jq -c 'if .value.error then . elif .value.exceptionDetails then {value: {error: \"the page script failed\"}} else {value: .value.result.value} end')\"
}
page() { isolated \"$1\"; printf %s \"$got\" | jq -c .value; }
settle() {
  sleep 1
  for _ in $(seq 20); do
    [ \"$(evaluate " <> expression(page_scripts.ready, []) <> " | jq -r '.value.result.value')\" = complete ] && return
    sleep 0.5
  done
}
empty() { isolated " <> expression(page_scripts.empty, []) <> "; }
"
}
