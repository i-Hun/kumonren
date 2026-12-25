#!/usr/bin/env python3
"""Recall question set and baselines for the memory engine decision (ADR-0020).

Usage: run.py check | fts [--json] | dense [--json]
              | rerank [--device DEVICE] [--json]
Protocol: the top 5 results for a question are compared with its `relevant`.
Each item an engine returns maps to its source record, duplicates are dropped
and the first 5 distinct records count.
Metric: issue #70 and ADR-0020 propose precision@5. This set replaces it with
recall@5 (hits / min(5, number of relevant)), because with 1 to 3 relevant
records strict precision@5 cannot exceed 0.28 here. The owner accepts the
replacement together with the threshold. A result is the mean over questions,
overall and per question language, with p50 and p95 latency per query.
In q06, q08, q21, q26, q33, q35, q44 and q47 every relevant record is in the
other language than the question; full-text search can hardly match those.
fts: PostgreSQL full text in Docker, `russian` config, OR of the question's
lexemes, ts_rank_cd then id; latency by psql `\\timing`.
dense: exact cosine, multilingual-e5-small on CPU, latency of embedding and
search; uv run --with sentence-transformers python -B <this file> dense
rerank: the best 300 records of dense, reordered by bge-reranker-v2-m3 on
--device (cpu by default); run it like dense. It is a REFERENCE row, not the
frozen baseline: the threshold is not recomputed from it.

Threshold of ADR-0020, accepted by the owner. A candidate engine passes only if
both hold:
1. SCORE, measured on the 200 records of this set only: at least 0.84
   (1.15 x the dense baseline 0.730, frozen).
2. LATENCY, recall p95 through the hub port at most 5 s, measured on a bank
   of 10,000 records, pad(records): the 200 plus generated distractors. 500
   queries (the 50 questions 10 times), concurrency 4; the report names the
   host and the device; reference host: AMD Ryzen 7 5800H, 16 threads, with an
   RTX 3080 Laptop GPU for embeddings and reranking. No language model call
   during recall.
   hub.py measures this through a running hub, with its engine.
If it does not pass, Hindsight is not taken and the decision returns to the
owner.
"""

import argparse
import json
import math
import random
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
RERANKER = "BAAI/bge-reranker-v2-m3"
RERANKER_REVISION = "953dc6f6f85a1b2dbfca4c34a2796e7dde08d41e"
CANDIDATES = 300  # Hindsight's own default limit
SEED = 70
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


def pad(records, total=10000):
    """The records plus distractors made of words of records in the same language."""
    rng = random.Random(SEED)
    words = {}
    for record in records:
        words.setdefault(record["lang"], []).extend(record["text"].split())
    padded = list(records)
    for number in range(1, total - len(records) + 1):
        like = rng.choice(records)  # keeps the language shares and text lengths
        text = " ".join(rng.choices(words[like["lang"]], k=len(like["text"].split())))
        padded.append({"id": f"p{number:05}", "lang": like["lang"], "text": text})
    return padded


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
    if not problems:  # padding needs valid records
        padded = pad(records)
        if len({record["id"] for record in padded}) != 10000:
            problems.append("pad does not give 10000 unique ids")
        if padded != pad(records):
            problems.append("pad is not deterministic")
    return problems


def score(ranked, relevant):
    first = list(dict.fromkeys(ranked))[:TOP]
    return len(set(first) & set(relevant)) / min(TOP, len(relevant))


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


def dense(records, questions, engine="dense", reorder=None):
    """Exact cosine; `reorder` may rank the best CANDIDATES records again."""
    from sentence_transformers import SentenceTransformer

    model = SentenceTransformer(MODEL, revision=REVISION, device="cpu")

    def embed(texts):
        return model.encode(texts, normalize_embeddings=True, show_progress_bar=False)

    ids = [record["id"] for record in records]
    passages = embed([f"passage: {record['text']}" for record in records])

    def answer(question):
        similarity = passages @ embed([f"query: {question}"])[0]
        best = [key for _, key in sorted(zip((-similarity).tolist(), ids))]
        return (reorder(question, best[:CANDIDATES]) if reorder else best)[:TOP]

    answer("warm-up")  # not measured
    ranked, times = [], []
    for question in questions:
        start = time.perf_counter()
        best = answer(question["question"])
        times.append((time.perf_counter() - start) * 1000)
        ranked.append(best)
    return summary(engine, questions, ranked, times)


def rerank(records, questions, device):
    import torch
    from sentence_transformers import CrossEncoder

    model = CrossEncoder(
        RERANKER, revision=RERANKER_REVISION, device=device, activation_fn=torch.nn.Identity()
    )
    texts = {record["id"]: record["text"] for record in records}

    def reorder(question, keys):
        pairs = [(question, texts[key]) for key in keys]
        scores = model.predict(pairs, batch_size=32, show_progress_bar=False).tolist()
        order = sorted(range(len(keys)), key=lambda n: -scores[n])  # stable: ties keep dense order
        return [keys[n] for n in order]

    result = dense(records, questions, "rerank", reorder)
    return result | {"reranker": RERANKER, "device": device}


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("command", choices=("check", "fts", "dense", "rerank"))
    parser.add_argument("--device", help="rerank: device of the reranker, cpu by default")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    if args.device is not None and args.command != "rerank":
        parser.error("--device configures the reranker, use it with rerank only")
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
    if args.command == "rerank":
        result = rerank(records, questions, args.device or "cpu")
    else:
        result = {"fts": fts, "dense": dense}[args.command](records, questions)
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    scores, latency = result["score"], result["latency_ms"]
    print(f"{result['engine']}: score {scores['all']:.3f} (en {scores['en']:.3f}, ru {scores['ru']:.3f})")
    print(f"latency per query: p50 {latency['p50']} ms, p95 {latency['p95']} ms")
    if "reranker" in result:
        print(f"reranker: {result['reranker']} on {result['device']}")


if __name__ == "__main__":
    main()
