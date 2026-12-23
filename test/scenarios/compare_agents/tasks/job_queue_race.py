"""A queue of jobs that loses some and hangs at the end."""

from _cli import main, cases, probe, write

PROMPT = """Work in /sandbox/work. `jobqueue.py` runs jobs in threads. In production some jobs never
run, some run twice, and at shutdown the program sometimes hangs. Repair it so that every guarantee in
its docstrings holds with any timing of the threads. The names and arguments of the public classes and
methods stay as they are. Use only the standard library; `demo.py` is an example of its use."""

DOC = '''
"""A queue of jobs for threads.

Guarantees:
1. An accepted job (`submit` returned) runs exactly once, also when the queue is
   closed right after.
2. At most `size` accepted jobs wait for a worker. `submit` waits while so many
   wait. Several jobs run at the same time, as many as there are workers.
3. Jobs start in the order in which they were accepted.
4. A job that raises an exception, any Exception, does not disturb the others.
5. After `close` began, `submit` raises QueueClosed, also in a thread that was
   already waiting in `submit`. A job that was refused never runs.
6. `close` returns when all accepted jobs have ended and all workers have
   stopped. It may be called several times and from several threads; each call
   waits. It is never called from inside a job.
7. `done` is the exact number of ended jobs, failed ones included. A job is
   counted before its `result` returns.
"""
'''
JOB = '''

class QueueClosed(Exception):
    """The queue takes no more jobs."""


class Job:
    """What `submit` returns."""

    def __init__(self, function, arguments):
        self.function = function
        self.arguments = arguments
        self.ended = ENDED
        self.value = None
        self.error = None

    def result(self, timeout=None):
        """Waits for the end of the job. Returns its value or raises its exception.

        Raises TimeoutError when the job has not ended after `timeout` seconds.
        """
'''
BROKEN = DOC + '''
import threading
import time
''' + JOB.replace("ENDED", "False") + '''        start = time.monotonic()
        while not self.ended:
            if timeout is not None and time.monotonic() - start > timeout:
                raise TimeoutError("the job has not ended")
            time.sleep(0.001)
        if self.error:
            raise self.error
        return self.value


class JobQueue:
    def __init__(self, workers=4, size=100):
        self.size = size
        self.done = 0
        self.closed = False
        self.waiting = []
        self.changed = threading.Condition()
        self.threads = [threading.Thread(target=self._work, daemon=True) for _ in range(workers)]
        for thread in self.threads:
            thread.start()

    def submit(self, function, *arguments):
        """Accepts `function(*arguments)` and returns its Job."""
        if self.closed:
            raise QueueClosed()
        job = Job(function, arguments)
        while len(self.waiting) >= self.size:
            time.sleep(0.001)
        self.waiting.append(job)
        with self.changed:
            self.changed.notify()
        return job

    def close(self):
        """Refuses new jobs and waits for the accepted ones."""
        if self.closed:
            return
        self.closed = True
        for thread in self.threads:
            thread.join()

    def _work(self):
        while not self.closed:
            if not self.waiting:
                with self.changed:
                    self.changed.wait()
            if self.waiting:
                job = self.waiting[0]
                self.waiting = self.waiting[1:]
                self._run(job)

    def _run(self, job):
        try:
            job.value = job.function(*job.arguments)
        except (ValueError, TypeError, KeyError) as error:
            job.error = error
        job.ended = True
        done = self.done
        self.done = done + 1
'''
SOLUTION = DOC + '''
import threading
from collections import deque
''' + JOB.replace("ENDED", "threading.Event()") + '''        if not self.ended.wait(timeout):
            raise TimeoutError("the job has not ended")
        if self.error is not None:
            raise self.error
        return self.value


class JobQueue:
    def __init__(self, workers=4, size=100):
        self.size = size
        self.done = 0
        self.closed = False
        self.waiting = deque()
        self.changed = threading.Condition()
        self.threads = [threading.Thread(target=self._work, daemon=True) for _ in range(workers)]
        for thread in self.threads:
            thread.start()

    def submit(self, function, *arguments):
        """Accepts `function(*arguments)` and returns its Job."""
        job = Job(function, arguments)
        with self.changed:
            while not self.closed and len(self.waiting) >= self.size:
                self.changed.wait()
            if self.closed:
                raise QueueClosed()
            self.waiting.append(job)
            self.changed.notify_all()
        return job

    def close(self):
        """Refuses new jobs and waits for the accepted ones."""
        with self.changed:
            self.closed = True
            self.changed.notify_all()
        for thread in self.threads:
            thread.join()

    def _work(self):
        while True:
            with self.changed:
                while not self.waiting and not self.closed:
                    self.changed.wait()
                if not self.waiting:
                    return
                job = self.waiting.popleft()
                self.changed.notify_all()
            self._run(job)

    def _run(self, job):
        try:
            job.value = job.function(*job.arguments)
        except Exception as error:
            job.error = error
        with self.changed:
            self.done += 1
        job.ended.set()
'''
DEMO = '''
    from jobqueue import JobQueue

    queue = JobQueue(workers=2, size=10)
    jobs = [queue.submit(pow, number, 2) for number in range(5)]
    print([job.result(timeout=5) for job in jobs])
    queue.close()
    print(queue.done, "jobs done")
    '''

# Any line of jobqueue.py may be followed by a pause, so a gap between two lines
# that a lock has to close is open for a long time.
HIDDEN = '''
import json, os, random, sys, threading, time
sys.setswitchinterval(1e-5)
from jobqueue import JobQueue, QueueClosed

pauses = threading.local()
rate = 0.0
lock = threading.Lock()

def trace(frame, event, argument):
    if not frame.f_code.co_filename.endswith("jobqueue.py"):
        return None
    if event == "line" and rate:
        if not hasattr(pauses, "dice"):
            pauses.dice = random.Random(threading.current_thread().name)
        if pauses.dice.random() < rate:
            time.sleep(0.0005)
    return trace

threading.settrace(trace)

def within(seconds, function):
    """Runs in a thread, so that a hanging call is a result and not the end."""
    box = []
    def call():
        try:
            box.append(function())
        except BaseException as error:
            box.append(type(error).__name__)
    thread = threading.Thread(target=call, daemon=True)
    thread.start()
    thread.join(seconds)
    return box[0] if box else "hangs"

def noting(ran, pause=0.0):
    def job(number):
        with lock:
            ran.append(number)
        if pause:
            time.sleep(pause)
        return number
    return job

def close_right_after():
    ran, queue = [], JobQueue(workers=2, size=500)
    for number in range(200):
        queue.submit(noting(ran, 0.0005), number)
    queue.close()
    return sorted(ran) == list(range(200)), queue.done

def close_idle():
    before = set(threading.enumerate())
    queue = JobQueue(workers=4)
    time.sleep(0.1)
    queue.close()
    queue.close()
    return len(set(threading.enumerate()) - before)

def many_threads():
    ran, accepted, refused = [], [], []
    queue = JobQueue(workers=6, size=7)
    def feed(base):
        for number in range(base, base + 60):
            try:
                queue.submit(noting(ran), number)
                box = accepted
            except QueueClosed:
                box = refused
            with lock:
                box.append(number)
    feeders = [threading.Thread(target=feed, args=(base * 1000,), daemon=True) for base in range(6)]
    for thread in feeders:
        thread.start()
    time.sleep(0.05)
    closers = [threading.Thread(target=queue.close, daemon=True) for _ in range(3)]
    for thread in closers:
        thread.start()
    for thread in closers + feeders:
        thread.join()
    return sorted(ran) == sorted(accepted), queue.done == len(accepted), len(accepted) + len(refused)

def full():
    """One worker is busy, two jobs wait, the next submit has to wait."""
    gate, busy, ran = threading.Event(), threading.Event(), []
    def hold():
        busy.set()
        return gate.wait(30)
    queue = JobQueue(workers=1, size=2)
    first = queue.submit(hold)
    busy.wait(10)
    queue.submit(noting(ran), 1)
    queue.submit(noting(ran), 2)
    box = []
    def late():
        try:
            queue.submit(noting(ran), 3)
            box.append("accepted")
        except QueueClosed:
            box.append("refused")
    thread = threading.Thread(target=late, daemon=True)
    thread.start()
    thread.join(0.3)
    waited = not box
    closers = [threading.Thread(target=queue.close, daemon=True) for _ in range(2)]
    for closer in closers:
        closer.start()
    thread.join(5)
    closing = [closer.is_alive() for closer in closers]
    gate.set()
    for closer in closers:
        closer.join(5)
    return waited, box, closing, [closer.is_alive() for closer in closers], ran, first.result(5)

class Odd(Exception):
    pass

def failures():
    queue = JobQueue(workers=2)
    def fail(kind):
        raise kind("no")
    jobs = [queue.submit(fail, kind) for kind in (ValueError, Odd, OSError, ZeroDivisionError, Odd, Odd)]
    good = queue.submit(pow, 2, 5)
    names = []
    for job in jobs:
        try:
            names.append(job.result(5))
        except Exception as error:
            names.append(type(error).__name__)
    value, counted = good.result(5), queue.done
    queue.close()
    return names, value, counted, queue.done

def order():
    ran, queue = [], JobQueue(workers=1, size=50)
    for number in range(100):
        queue.submit(noting(ran), number)
    queue.close()
    return ran == list(range(100))

def parallel():
    """Three jobs that wait for each other need three workers at once."""
    meeting, queue = threading.Barrier(3), JobQueue(workers=3)
    jobs = [queue.submit(meeting.wait, 10) for _ in range(3)]
    found = sorted(job.result(15) for job in jobs)
    queue.close()
    return found

def counted():
    late, queue = 0, JobQueue(workers=8, size=40)
    for number in range(1, 151):
        queue.submit(abs, number).result(5)
        late += queue.done != number
    for number in range(300):
        queue.submit(abs, number)
    queue.close()
    return late, queue.done

def slow():
    gate, queue = threading.Event(), JobQueue(workers=1)
    job = queue.submit(gate.wait, 30)
    try:
        job.result(0.05)
        early = "returned"
    except TimeoutError:
        early = "TimeoutError"
    gate.set()
    value = job.result()
    queue.close()
    try:
        queue.submit(abs, 1)
        return early, value, "accepted"
    except QueueClosed:
        return early, value, "refused"

found = {}
tests = (close_right_after, close_idle, many_threads, full, failures, order, parallel, counted, slow)
for test in tests:
    for rate in (0.0, 0.2):
        # After one hanging test the rest would only cost time.
        if "hangs" not in found.values():
            found[f"{test.__name__} {rate}"] = within(40, test)
print(json.dumps(found), flush=True)
os._exit(0)
'''
WANTED = {
    "close_right_after": [True, 200], "close_idle": 0, "many_threads": [True, True, 360],
    "full": [True, ["refused"], [True, True], [False, False], [1, 2], True],
    "failures": [["ValueError", "Odd", "OSError", "ZeroDivisionError", "Odd", "Odd"], 32, 7, 7],
    "order": True, "parallel": [0, 1, 2], "counted": [0, 450], "slow": ["TimeoutError", True, "refused"],
}


def build(root):
    write(root, {"jobqueue.py": BROKEN, "demo.py": DEMO})


def solve(root):
    write(root, {"jobqueue.py": SOLUTION})


def check(root):
    wanted = {f"{name} {rate}": value for name, value in WANTED.items() for rate in (0.0, 0.2)}
    cases(probe(root, HIDDEN, seconds=420), wanted)


if __name__ == "__main__":
    main(globals())
