# Can unchanged Hermes suspend a tool call and resume it elsewhere?

**Archived comparison only.** The adapter proposal and chapter references below belong to the superseded design. [ADR-0014](../adr/0014-agent-runtime-hermes-python.md) mandates the native Gleam Engine; no Hermes integration ships or gates release.

**Verdict: partial.** Do not treat the native pause/resume assumption in chapters 4, 6 and 10 as binding. The tested release can persist an unanswered call, expose its arguments before execution and consume an externally supplied result **as history for a new turn**. Those are useful building blocks, not a durable paused invocation, an execution fence or a model policy. Chapter 6 specifies the adapter obligations that follow from these results.

Scope: spec revision `d6342ef5`, README §6 question 2 and chapter 6. Tested [NousResearch/hermes-agent v1.0.0](https://github.com/NousResearch/hermes-agent/tree/2e0157dd930767521e3f9ed1a7f61a7b59a0576d), not a moving branch. The upstream remote advertised annotated tag object `c53eb4ed1981d8343aa7f64dbdf2444b3628a7a1`; its peeled commit, local HEAD and `git get-tar-commit-id` all returned `2e0157dd930767521e3f9ed1a7f61a7b59a0576d`. The commit was also reachable from the local tracking ref for upstream main. This checks Git identity, not a signature. Hermes ran from the `git archive HEAD` export, not from the checkout.

## Evidence

All 17 modes completed with their expected assertions on a fresh export (runner exit 0). For example, `pause` ran in PID 3568347, `inject` in 3570406 and `repeat` in 3572032. The results below distinguish an observed capability from a required guarantee.

| Question | Experiment and observation | Consequence |
|---|---|---|
| 1. Pause inside a tool? | `pause`: the handler waits before its simulated effect. The conversation thread remains alive; no result has been recorded. `directive`: an invented `action=pause` is ignored and the handler **runs**. `block`: `HOLD` becomes a tool error and the model gets another request. `stop`: block plus `interrupt()` stops the turn but still records the error. | A live wait, a veto and cancellation are distinct. None returned a durable, releasable pending call. Do not wait for a job in a hook. |
| 2. Transfer to another process? | Exit abruptly while inside the handler. Copy only the stopped process’s entire `HERMES_HOME` to a new location for each reader. A fresh interpreter reads `user → assistant(tool_calls: call_17)` from the store. In `raw`, passing it directly to a new turn sends only `system → user`; the unanswered call does not reach the wire in this fixture. | **Yes for the transcript**, not for a thread, execution cursor or pending-operation record. Load the original rows before replay cleanup. |
| 3. Inject without replay? | `inject`: append a `tool` row for `call_17` with `receipt-17`, read back and pass the history to `run_conversation`. First request: `system → user → assistant(call_17) → tool(call_17, receipt-17) → user(continue)`. No handler ran. `null` still emitted `user(null)`. `duplicate` retained two receipt rows in storage even though one was sent. `repeat`: when the fake model proposed the identical action and ID again, Hermes assigned `call_17_d2` and executed it. | **Possible as a new turn**, not transparent stack resumption. A normal final reply does not cause automatic re-execution; an explicit re-proposal can. Wire cleanup is not delivery deduplication. |
| 4. Intercept before mutation? | `allow`: the registered `pre_tool_call` saw session, turn, `call_17`, `probe_write` and `{n: 7}` before handler entry and effect. `block` prevented both. `broken`: a registered callback raising `RuntimeError` also blocked with a tool error. | **Yes for this plugin dispatch.** It can reserve an operation key. This is not proof that every effect passes the hook or that the arguments cannot subsequently change. |
| 5. Enforce one selected model? | Explicit custom route: `chosen-17` on both tool-round requests and on the explicitly pinned compression helper. `error`: one 401, failure, no alternate. `fallback`: the same 401 with a configured backup produced a visible fallback notice and a second request to `backup`. `aux-other`: a separately configured compression call sent `aux-29`. `unset`: omitting the constructor model sent an empty ID despite the profile default. `mismatch`: a 200 naming `other` was accepted. The startup policy helper separately mapped `chosen-17` to `nous/welcome` for the welcome host. | **Controllable on the tested route, not a universal guarantee.** A fallback notice is not silent substitution. The mismatch test shows lack of rejection, not which model truly served a request. The empty-ID test checks the outbound request, not whether a real provider would accept it. |

### Source checks at the pin

- `agent/turn_tool_round.py:139–180` flushes the assistant call before dispatch and stops on failed persistence. `agent/session_persistence.py:350–369` writes the batch. `agent/agent_init.py:1052–1058` initializes **filesystem** checkpoints; `agent/turn_finalizer.py:682–704` treats `pending_tool_result` there as failure, not a wake handle.
- `persistence_assembly.py:221`, `persistence/conversation/messages.py:1174–1185,1298` expose storage, not checkpoint consumption. A plain append without a lease holder is unfenced. `agent/turn_context.py:1481–1497` canonicalizes replay; `agent/replay_cleanup.py:120–144` drops dangling calls classified as read-only or produces an unknown-effect notice for side-effecting ones. Do not generalize the `raw` result to all tools.
- `agent/conversation_loop.py:1823–1846` starts a turn with history; `agent/turn_context.py:770,1325` builds and appends the user row. `agent/turn_tool_validation.py:116–127` repairs reused call IDs. No public suspend/resolve pair was found on the examined path.
- `hermes_cli/plugins.py:1292–1339` processes modify, block and approve, not pause. `agent/tool_executor.py:667–681,707–732` runs the hook before guardrails; an exception escaping the dispatcher itself falls through, unlike the callback failure caught by `hermes_cli/plugins_dispatch.py:308–318,359–370`. That dispatcher can also skip callbacks in safe-worker mode. Keep the effect boundary independently closed.
- `agent/agent_init.py:359–370` and `hermes_cli/anon_auth.py:275–285` normalize/pin at startup. `agent/agent_init_fallback.py:12–34` and `agent/chat_completion_helpers.py:1969–1984` control main fallback. `agent/auxiliary_client.py:5910–5938,7773` resolves auxiliary requests separately.

## Proposed adapter contract, not tested product behavior

1. **Plan before execution.** Limit effectful tools to trusted runtime wrappers. Bind a durable operation key to agent, session, original turn, logical call/ordinal, tool, authority and canonical final arguments digest. Verify the binding again at the sole effect gateway; missing registration, missing key or changed arguments must not execute. A changed intent needs new approval. Do not use the model’s call ID alone. Reject mixed batches until every sibling can be accounted for.
2. **Yield at a durable boundary.** A wrapper proposes `pending_approval`, `pending_job` or `pending_call`; the runtime must stop further dispatch and model calls, store a versioned pre-result transcript plus outstanding call identities, operation key, deadline and checkpoint ID, and commit the home generation before releasing the pod/token. Do not use process death as a checkpoint protocol. If ending the turn creates a placeholder, keep a separate authoritative continuation prefix; never append a second answer behind an error and call it a resume. Validate a clean yield mechanism separately or require an upstream API if true in-call suspension is mandatory.
3. **Resolve once.** Under the §6.7 interpretation, the gateway executes approved parameters, not the resuming agent. Record the outcome durably by operation key and reconcile unknown execution before retry. Use a unique checkpoint claim, fenced session writer, durable receipt and recoverable commit state across crashes. Reject stale generations; accept newer ones only with a matching session and pending call. Return `already_resumed` for completed duplicates, `orphaned` for reset sessions. Apply background authorization and issue a fresh turn token. Pair each outcome before replay; use an explicitly identified continuation turn, not a fabricated human message. Gate re-proposals against the ledger even if Hermes gives them new IDs.
4. **Enforce routing outside Hermes.** Reject missing selection before dispatch. Bind the canonical model to the turn token (`mdl`); permit only the model gateway, with exact checks on all main, retry, helper and child requests. Disable independent fallbacks and unused helpers. Require trusted actual-route accounting; reject mismatches. Any permitted fallback must be explicitly authorized and reported, not inferred from agent success.

## Reproduction

Linux, Bash, Git, GNU tar/coreutils, CPython 3.14.9, HTTPX 0.28.1 and OpenAI Python 2.54.0. The run used an existing dependency environment with `-ISB` (no site startup, editable-install hooks or bytecode writes), adding only the archive and the interpreter’s dependency directory. The optional `uv` command below is for provisioning from the pinned lock, not a claim that a clean dependency install was tested. Use an absolute interpreter path. Set `TMPDIR` to an existing private scratch directory, `UPSTREAM` to the source checkout at the pin and `PROBE` to the absolute path where you save the Python block as `probe.py`. The shell fails on a different HEAD. Network access is only needed for provenance and optional dependency provisioning, not the probes.

```bash
set -euo pipefail
pin=2e0157dd930767521e3f9ed1a7f61a7b59a0576d
remote=https://github.com/NousResearch/hermes-agent.git
test "$(git -C "${UPSTREAM:?}" rev-parse HEAD)" = "$pin"
test "$(git -C "$UPSTREAM" rev-parse 'v1.0.0^{commit}')" = "$pin"
test "$(git ls-remote "$remote" 'refs/tags/v1.0.0^{}' | cut -f1)" = "$pin"
base=$(mktemp -d "${TMPDIR:?}/hermes-export.XXXXXX")
SRC="$base/src"
mkdir "$SRC"
git -C "$UPSTREAM" archive HEAD > "$base/source.tar"
test "$(git get-tar-commit-id < "$base/source.tar")" = "$pin"
tar -xf "$base/source.tar" -C "$SRC"
# Optional if there is no dependency environment (uv 0.12.7):
# (cd "$SRC" && UV_PROJECT_ENVIRONMENT="$base/venv" uv sync --frozen --no-dev --no-install-project --python 3.14.9)
# PYTHON="$base/venv/bin/python"
set -euo pipefail
ulimit -c 0
P=${PYTHON:-$(command -v python)}
R=$(mktemp -d "${TMPDIR:?}/hermes-check.XXXXXX")
probe=${PROBE:?}
cd "${SRC:?}"
for m in pause raw inject null repeat duplicate allow directive block broken stop error fallback mismatch unset aux aux-other; do
  mkdir "$R/$m"
  case "$m" in raw|inject|null|repeat|duplicate) cp -a "$R/pause/h" "$R/$m/h";; esac
  env -i HOME="$R/$m" HERMES_HOME="$R/$m/h" TMPDIR="$R/$m" PATH=/usr/bin:/bin \
    timeout 60 "$P" -ISB "$probe" "$m"
done
```

### `probe.py`

```python
import sys, sysconfig, os, json, threading
from pathlib import Path
root = Path.cwd()
sys.path[:0] = [str(root), sysconfig.get_path('purelib')]
def deny(event, args):
    if event in ('socket.connect','socket.getaddrinfo','socket.sendto','subprocess.Popen','os.system'):
        raise PermissionError(event)
sys.addaudithook(deny)
mode = sys.argv[1]
home = Path(os.environ['HERMES_HOME'])
home.mkdir(parents=True, exist_ok=True)
url = 'https://probe.invalid/v1'
model = 'chosen-17'
route = dict(provider='custom', model=model, base_url=url, api_key='fake')
aux = dict(title_generation=dict(enabled=False))
if mode=='aux-other': aux['compression']=dict(route,model='aux-29')
config = dict(auxiliary=aux,model=dict(default=model,provider='custom',base_url=url,api_key='fake',streaming=False))
(home/'config.yaml').write_text(json.dumps(config))
import httpx
wire, events, hooks, hosts = [], [], [], []
def send(self, request, **kw):
    if request.url.path != '/v1/chat/completions':
        return httpx.Response(404, request=request, json={})
    b = json.loads(request.content)
    wire.append(b)
    hosts.append(request.url.host)
    print('POST',request.url.host,b['model'],[m['role'] for m in b['messages']],b.get('stream'),flush=True)
    if mode in ('error','fallback') and b['model']==model:
        return httpx.Response(401, request=request,json={'error':{'message':'invalid api key','type':'authentication_error'}})
    call = len(wire)==1 and mode in ('pause','block','stop','allow','broken','repeat','directive')
    msg = dict(role='assistant',content='finished')
    if call:
        msg.update(content=None,tool_calls=[dict(id='call_17',type='function',function=dict(name='tool_call',arguments=json.dumps({'calls':[dict(name='probe_write',arguments={'n':7})]})))])
    return httpx.Response(200,request=request,json=dict(id='chatcmpl-17',object='chat.completion',created=1,
        model='other' if mode=='mismatch' else b['model'],choices=[dict(index=0,message=msg,finish_reason='tool_calls' if call else 'stop')],
        usage=dict(prompt_tokens=10,completion_tokens=5,total_tokens=15)))
httpx.Client.send = send
import run_agent
from persistence_assembly import open_persistence, profile_scope
from persistence.conversation.messages import NewMessage
from hermes_cli.plugins import PluginContext, PluginManifest, get_plugin_manager
from agent.auxiliary_client import call_llm
ctx = PluginContext(PluginManifest(name='probe'),get_plugin_manager())
entered = threading.Event()
def effect(args, **kw):
    events.append('entry')
    if mode=='pause':
        entered.set()
        threading.Event().wait(60)
        return 'expired'
    events.append('effect')
    return 'written'
def hook(**kw):
    events.append('pre')
    hooks.append(kw)
    print('pre',kw['tool_name'],kw['args'],kw['tool_call_id'],flush=True)
    if mode=='directive': return dict(action='pause',message='HOLD')
    if mode=='broken': raise RuntimeError('no ledger')
    if mode=='stop': agent.interrupt()
    if mode in ('block','stop'): return dict(action='block',message='HOLD')
ctx.register_hook('pre_tool_call',hook)
ctx.register_tool('probe_write','probe',dict(name='probe_write',description='fake',parameters=dict(type='object',properties={'n':{'type':'integer'}},required=['n'])),effect)
db = open_persistence(profile_scope())
sid = 'session17'
from hermes_cli.anon_auth import pin_model_for_route
assert pin_model_for_route('nous','https://welcome-api.nousresearch.com/v1',model)=='nous/welcome'
if mode=='unset': route.pop('model')
agent = run_agent.AIAgent(**route,quiet_mode=True,max_iterations=4,enabled_toolsets=['probe'],session_id=sid,persistence=db,
    skip_context_files=True,skip_memory=True,skip_background_review=True,
    fallback_model=dict(route,model='backup') if mode=='fallback' else [])
def read():return [m.as_openai_message() for m in db.messages.read_conversation(sid)]
def run(msg='do it',hist=None):
    r=agent.run_conversation(msg,conversation_history=hist)
    print('result',r.get('final_response'),r.get('interrupted'),r.get('failed'),events,flush=True)
    return r
def check():
    for name,mod in list(sys.modules.items()):
        if name.split('.')[0] in ('run_agent','agent','tools','hermes_cli','persistence','persistence_assembly') and getattr(mod,'__file__',None):
            assert Path(mod.__file__).resolve().is_relative_to(root),name
    for h in hooks:
        assert h['session_id']==sid and h['turn_id'] and h['tool_name']=='probe_write' and h['args']=={'n':7}
        assert h['tool_call_id']!='call_17' if mode=='repeat' else h['tool_call_id']=='call_17'
    assert hosts and set(hosts)=={'probe.invalid'}
    expected={'fallback':[model,'backup'],'aux-other':['aux-29'],'unset':['']}.get(mode,[model]*len(wire))
    assert [b['model'] for b in wire]==expected
    if mode not in ('allow','directive','block','broken','repeat','fallback'): assert len(wire)==1
    print('PASS',mode,os.getpid(),events,flush=True)
if mode=='pause':
    t=threading.Thread(target=run,daemon=True);t.start()
    assert entered.wait(20)
    assert t.is_alive() and events==['pre','entry'] and len(wire)==1
    assert [m['role'] for m in read()]==['user','assistant']
    assert read()[-1]['tool_calls'][0]['id']=='call_17'
    check()
    os._exit(0)
elif mode in ('raw','inject','null','repeat','duplicate'):
    hist=read()
    assert [m['role'] for m in hist]==['user','assistant']
    assert hist[-1]['tool_calls'][0]['id']=='call_17'
    if mode!='raw':
        for _ in range(2 if mode=='duplicate' else 1):
            db.messages.append(sid,NewMessage.from_live(dict(role='tool',content='receipt-17',tool_name='probe_write',tool_call_id='call_17')))
        hist=read()
    print('history',[(m['role'],m.get('content')) for m in hist])
    cue=None if mode=='null' else 'continue'
    r=run(cue,hist)
    sent=wire[0]['messages']
    assert r['final_response']=='finished'
    if mode=='raw':
        assert not any(m.get('tool_calls') or m['role']=='tool' for m in sent)
    else:
        assert sent[-3]['tool_calls'][0]['id']=='call_17'
        assert [m for m in sent if m['role']=='tool']==[dict(role='tool',content='receipt-17',tool_call_id='call_17')]
        assert sent[-1]==dict(role='user',content=cue)
        assert sum(m.get('content')=='receipt-17' for m in read())==(2 if mode=='duplicate' else 1)
    assert events==(['pre','entry','effect'] if mode=='repeat' else [])
    print('after',[(m['role'],m.get('content')) for m in read()])
elif mode in ('aux','aux-other'):
    call_llm(task='compression',messages=[dict(role='user',content='test')],**(route if mode=='aux' else {}))
else:
    r=run()
    if mode in ('block','broken','stop'):
        assert events==['pre']
        assert any(m['role']=='tool' and ('no ledger' if mode=='broken' else 'HOLD') in m['content'] for m in read())
        assert bool(r.get('interrupted'))==(mode=='stop')
        assert len(wire)==(1 if mode=='stop' else 2)
    elif mode in ('allow','directive'):
        assert events==['pre','entry','effect'] and len(wire)==2
    elif mode=='error': assert r['failed'] and len(wire)==1
    else: assert r['final_response']=='finished'
check()
```

### What the fixture does not establish

Each `PASS` means that the observed behavior matched the assertion, **including negative controls**. Each mode gets a separate interpreter, empty inherited environment except the listed variables and a private home. The program registers an in-memory plugin through the real plugin context, not plugin discovery. It uses the real agent, persistence, tool dispatch, auxiliary client and request serialization. `httpx.Client.send` is replaced in the test process only. The fake endpoint accepts even malformed requests; the audit hook denies ordinary Python network and subprocess attempts but is not an OS sandbox. `effect` is an in-memory event, `receipt-17` a fixture, not an executed approval. The route-policy helper is called directly without contacting the named host.

The copy models a cold process restart, not a live SQLite backup, manifest commit, pod migration or failure-safe recovery protocol. This is one synchronous, non-streaming Chat Completions route, one tool inside a `tool_call` envelope, no real job, MCP service, terminal, provider, parallel dispatch or credential rotation. The compression test calls the auxiliary helper, not a context overflow. Title generation, memory and background review are disabled. Other provider APIs, repeated delivery races and all possible effect paths remain unverified. The probe uses Python embedding, plugin and storage interfaces beyond the four extension points listed in §6.1; the embedding surface is a versioned adapter dependency, not a stable upstream guarantee.
