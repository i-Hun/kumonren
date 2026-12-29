//// The Python that runs a program of `run_script` in the sandbox: it gives the
//// program `call_tool`, which answers from the files of earlier calls.

pub const source =
  "import json, os, sys, threading

_directory, _count = sys.argv[1], int(sys.argv[2])
_next = 0


class ToolError(Exception):
    pass


class Answer(str):
    left_out = False


def call_tool(tool, arguments=None):
    global _next
    if threading.current_thread() is not threading.main_thread():
        raise RuntimeError('call_tool works only in the main thread')
    request = json.dumps(
        {'tool': tool, 'arguments': {} if arguments is None else arguments},
        ensure_ascii=False, allow_nan=False)
    _next += 1
    if _next > _count:
        with open(os.path.join(_directory, 'request.json'), 'w', encoding='utf-8') as file:
            file.write(request)
        os._exit(0)
    with open(os.path.join(_directory, '%d.json' % _next), encoding='utf-8') as file:
        made = json.load(file)
    if made['request'] != request:
        print('stopped: call %d is not the same as in the run before' % _next, flush=True)
        os._exit(70)
    reply = made['reply']
    if 'answer' not in reply:
        raise ToolError(reply['error'])
    answer = Answer(reply['answer'])
    answer.left_out = bool(reply.get('left_out'))
    return answer


with open(os.path.join(_directory, 'script.py'), encoding='utf-8') as _file:
    _source = _file.read()
exec(compile(_source, 'script.py', 'exec'),
     {'__name__': '__main__', 'call_tool': call_tool, 'ToolError': ToolError})
"
