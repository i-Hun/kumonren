#!/usr/bin/env python3
"""Recall question set and baselines for the memory engine decision (ADR-0020).

Usage: run.py check | fts [--json] | dense [--json]
Protocol: the top 5 of all records.jsonl for a question are compared with its
`relevant`. Score: hits in top 5 / min(5, number of relevant), the mean overall
and per question language; p50 and p95 latency per query.
fts: PostgreSQL full text in Docker, `russian` config, OR of the question's
lexemes, ts_rank_cd then id; latency by psql `\\timing`.
dense: exact cosine, multilingual-e5-small on CPU, latency of embedding and
search; uv run --with sentence-transformers python -B <this file> dense
PROPOSED threshold, not in force until the owner accepts ADR-0020: a candidate
engine passes if its score is at least 1.15 times the best baseline score AND
recall p95 through the hub port is at most 300 ms, measured on CPU only, 10,000
records in the person's bank (this set padded with generated distractors), 500
queries, concurrency 4, no language model call during recall. If it does not
pass, Hindsight is not taken and the decision returns to the owner.
"""

import argparse
import json
import math
import re
import signal
import subprocess
import sys
import time
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
TOP = 5
IMAGE = "postgres:18-alpine"
MODEL = "intfloat/multilingual-e5-small"
REVISION = "614241f622f53c4eeff9890bdc4f31cfecc418b3"
PSQL = "psql -h 127.0.0.1 -U postgres -X -q -At -v ON_ERROR_STOP=1".split()
# A lexeme is quoted by the rules of tsquery, not of SQL.
SCHEMA = r"""create table record (id text primary key, doc tsvector not null);
insert into record select id, to_tsvector('russian', text)
  from json_to_recordset({data}) as r(id text, text text);
create index on record using gin (doc);
analyze record;
create function any_of(question text) returns tsquery language sql stable as $$
  select string_agg('''' || replace(replace(lexeme, '\', '\\'), '''', '''''') || '''', ' | ')::tsquery
  from unnest(to_tsvector('russian', question))
$$;"""


def load():
    texts = [(HERE / f"{name}.jsonl").read_text("utf-8") for name in ("records", "questions")]
    return [[json.loads(line) for line in text.splitlines() if line.strip()] for text in texts]


def check(records, questions):
    """Returns what is wrong with the data, nothing if it is valid."""
    problems = []
    if not 180 <= len(records) <= 220:
        problems.append(f"need about 200 records, got {len(records)}")
    if len(questions) != 50:
        problems.append(f"need 50 questions, got {len(questions)}")
    languages = Counter(q["lang"] for q in questions)
    if languages != {"en": 30, "ru": 20}:
        problems.append(f"need 30 English and 20 Russian questions, got {dict(languages)}")
    for kind, rows in (("record", records), ("question", questions)):
        counts = Counter(row["id"] for row in rows)
        problems += [f"duplicate {kind} id {key}" for key, count in counts.items() if count > 1]
    bad = [r["id"] for r in records if r["lang"] not in ("en", "ru") or not r["text"].strip()]
    problems += [f"{key}: needs lang en or ru and a text" for key in bad]
    known = {record["id"] for record in records}
    for question in questions:
        key, relevant = question["id"], question["relevant"]
        if not 1 <= len(relevant) <= 3:
            problems.append(f"{key}: needs 1 to 3 relevant records")
        if len(set(relevant)) != len(relevant):
            problems.append(f"{key}: repeated relevant id")
        problems += [f"{key}: unknown record {r}" for r in relevant if r not in known]
    return problems


def score(ranked, relevant):
    return len(set(ranked[:TOP]) & set(relevant)) / min(TOP, len(relevant))


def percentile(values, share):
    return sorted(values)[math.ceil(len(values) * share / 100) - 1]  # nearest rank


def summary(engine, questions, ranked, times):
    scores = [score(ids, q["relevant"]) for q, ids in zip(questions, ranked)]

    def mean(lang=None):
        chosen = [s for q, s in zip(questions, scores) if lang in (None, q["lang"])]
        return round(sum(chosen) / len(chosen), 4)

    return {
        "engine": engine,
        "score": {"all": mean(), "en": mean("en"), "ru": mean("ru")},
        "latency_ms": {f"p{p}": round(percentile(times, p), 3) for p in (50, 95)},
        "questions": [{"id": q["id"], "score": s, "top": t} for q, s, t in zip(questions, scores, ranked)],
    }


def docker(*args, stdin=None):
    done = subprocess.run(["docker", *args], input=stdin, capture_output=True, text=True, timeout=300)
    if done.returncode:
        raise SystemExit(f"docker {args[0]} failed: {done.stderr.strip()}")
    return done.stdout


def fts_script(records, questions):
    def literal(text):
        return "'" + text.replace("'", "''") + "'"

    def query(text):
        return (
            f"select id from record, any_of({literal(text)}) as q where doc @@ q"
            f" order by ts_rank_cd(doc, q) desc, id limit {TOP};"
        )

    script = [SCHEMA.replace("{data}", literal(json.dumps(records, ensure_ascii=False)))]
    script += [query(questions[0]["question"]), "\\timing on"]  # warm-up, not measured
    for question in questions:
        script += [f"\\echo @{question['id']}", query(question["question"])]
    return "\n".join(script) + "\n"


def parse_fts(output, questions):
    blocks = {rows[0]: rows[1:] for rows in (part.splitlines() for part in output.split("@")[1:])}
    ranked = [[row for row in blocks[q["id"]] if not row.startswith("Time:")] for q in questions]
    times = [float(re.search(r"Time: ([0-9.]+)", "\n".join(blocks[q["id"]]))[1]) for q in questions]
    return ranked, times


def fts(records, questions):
    name = f"memory-recall-{time.time_ns()}"
    # A terminated run must still remove its container.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        docker("run", "--rm", "-d", "--name", name, "-e", "POSTGRES_HOST_AUTH_METHOD=trust", IMAGE)
        # Over TCP: the temporary server of the image's init listens on a socket only.
        ready = ["docker", "exec", name, "pg_isready", "-h", "127.0.0.1", "-U", "postgres"]
        deadline = time.monotonic() + 60
        while subprocess.run(ready, capture_output=True, timeout=30).returncode:
            if time.monotonic() > deadline:
                raise SystemExit("PostgreSQL did not start in 60 s")
            time.sleep(0.5)
        output = docker("exec", "-i", name, *PSQL, stdin=fts_script(records, questions))
    finally:
        subprocess.run(["docker", "rm", "-f", "-v", name], capture_output=True, timeout=60)
    return summary("fts", questions, *parse_fts(output, questions))


def dense(records, questions):
    from sentence_transformers import SentenceTransformer

    model = SentenceTransformer(MODEL, revision=REVISION, device="cpu")

    def embed(texts):
        return model.encode(texts, normalize_embeddings=True, show_progress_bar=False)

    ids = [record["id"] for record in records]
    passages = embed([f"passage: {record['text']}" for record in records])
    embed(["query: warm-up"])
    ranked, times = [], []
    for question in questions:
        start = time.perf_counter()
        similarity = passages @ embed([f"query: {question['question']}"])[0]
        best = sorted(zip((-similarity).tolist(), ids))[:TOP]
        times.append((time.perf_counter() - start) * 1000)
        ranked.append([key for _, key in best])
    return summary("dense", questions, ranked, times)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("command", choices=("check", "fts", "dense"))
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    try:
        records, questions = load()
        problems = check(records, questions)
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        raise SystemExit(f"cannot read the data: {error!r}")
    if problems:
        raise SystemExit("\n".join(problems))
    if args.command == "check":
        print(f"data ok: {len(records)} records, {len(questions)} questions")
        return
    result = {"fts": fts, "dense": dense}[args.command](records, questions)
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    scores, latency = result["score"], result["latency_ms"]
    print(f"{result['engine']}: score {scores['all']:.3f} (en {scores['en']:.3f}, ru {scores['ru']:.3f})")
    print(f"latency per query: p50 {latency['p50']} ms, p95 {latency['p95']} ms")


if __name__ == "__main__":
    main()
