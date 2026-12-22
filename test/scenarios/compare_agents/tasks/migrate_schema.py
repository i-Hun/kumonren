"""A SQLite file with dirty rows moves to a new schema."""

import random
import shutil
import sqlite3
import sys
import tempfile
from contextlib import closing
from pathlib import Path

from _cli import main, need, run, same, short, write

PROMPT = """Work in /sandbox/work. `shop.db` is a SQLite database with an old schema and dirty rows.
Write `migrate.py`, so that `python3 migrate.py FILE` moves such a database in place to the schema in
`schema.txt` by the rules in `RULES.txt`. Use only the standard library of Python (there is no sqlite3
program here). The script must work for every database with the old tables, not only for this one.
In the end run it on `shop.db`."""

OLD = """
CREATE TABLE customers (id INTEGER PRIMARY KEY, name TEXT, email TEXT, joined TEXT);
CREATE TABLE orders (id INTEGER PRIMARY KEY, customer_id INTEGER, total TEXT, status TEXT, day TEXT);
CREATE INDEX orders_by_customer ON orders (customer_id);
"""
NEW = """
CREATE TABLE clients (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  email TEXT NOT NULL UNIQUE
);
CREATE TABLE purchases (
  id INTEGER PRIMARY KEY,
  client_id INTEGER NOT NULL REFERENCES clients (id),
  amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
  status TEXT NOT NULL CHECK (status IN ('new', 'paid', 'cancelled')),
  day TEXT NOT NULL
);
CREATE INDEX purchases_by_client ON purchases (client_id);
CREATE TABLE rejected (
  source TEXT NOT NULL,
  source_id INTEGER NOT NULL,
  reason TEXT NOT NULL,
  PRIMARY KEY (source, source_id)
);
"""
RULES = """
    Every row of the old tables goes to a new table with the same id, or to `rejected` with the name of
    the old table, its id and one reason: the first in the lists below that applies. "Trimmed" means
    without spaces at both ends. NULL is treated as an empty text.

    customers -> clients
      name    trimmed
      email   trimmed, in small letters
      no_name          the name is empty
      bad_email        the email is not: one or more characters, one @, one or more characters, with no
                       space and no second @ anywhere
      duplicate_email  a customer with a smaller id, who is not rejected, has the same new email

    orders -> purchases
      client_id     the customer; when that one was rejected as duplicate_email, the client who has the
                    email now
      amount_cents  the total, trimmed, in cents. A total is digits, and perhaps a point or a comma
                    with one or two digits after it: 12, 12.5 and 12,50 are fine
      status        trimmed, in small letters; canceled becomes cancelled
      day           YYYY-MM-DD; the old day, trimmed, is YYYY-MM-DD or DD.MM.YYYY and exists in the
                    calendar
      no_client     there is no such customer, or he was rejected for another reason
      bad_amount    the total has another form, or it is zero
      bad_status    the status is none of new, paid, cancelled
      bad_day       the day has another form or does not exist

    Afterwards the old tables are gone and PRAGMA user_version is 2. In an old database it is 0.
    Everything happens in one transaction: when anything fails, for example because an old table is
    missing, the exit code is not 0 and the file holds exactly what it held before.
    A database with user_version 2 is left alone, exit code 0.
    """


def connect(path):
    """By hand: Python must not begin or end transactions by itself."""
    return closing(sqlite3.connect(path, isolation_level=None))


def rows(seed, size):
    """Old customers and orders; the first ones show every rule once."""
    dice = random.Random(seed)
    customers = [
        (1, "Ann", "ann@example.com", "2024-01-01"), (2, " Bob ", " BOB@Example.com ", None),
        (3, "", "ann@example.com", None), (4, "Ann B", "ANN@example.com", None), (5, "Cy", "cy.example.com", None),
        (6, None, None, None), (7, "Di", "di@@example.com", None), (8, "Ed", "ed @example.com", None),
        (9, "  ", "nine@example.com", None), (10, "Nina", "nine@example.com", None), (11, "Flo", None, None),
        (12, "Gus", "@example.com", None), (13, "Hal", "hal@", None), (14, "Zoë", "zoe@example.com", None),
        (15, "O'Neil", "bob@example.com", None), (16, "Ida", "i@d@a", None),
    ]
    totals = ("12", "12.5", "12,50", " 7 ", "0.01", "007", "19.99", "1,1", "0.29", "4.35", "1000000.10",
              "", None, "0", "0.00", "-5", "1.234", "1 000", "abc", ".5", "5.", "1.2.3", "1e3", "+4", "12.5 EUR")
    states = ("new", "paid", "cancelled", "Canceled", " PAID ", "NEW", "lost", "", None, "pa id")
    days = ("2026-02-28", "28.02.2026", "29.02.2024", " 2025-12-31 ", "2026-02-29", "31.04.2026", "2026-13-01",
            "2026/01/01", "1.2.2026", "", None, "20260101", "2026-01-01T00:00", "01.13.2026")
    orders = [(1, total, "new", "2026-01-01") for total in totals]
    orders += [(2, "5", state, "2026-01-01") for state in states]
    orders += [(4, "5", "paid", day) for day in days]
    orders += [(who, "3.30", "paid", "01.05.2026") for who in range(18)] + [(None, "1", "new", "2026-01-01")]
    orders += [(3, "x", "y", "z"), (1, "x", "y", "z"), (1, "1", "y", "z"), (15, "8", "canceled", "09.09.2026")]
    for number in range(17, size):
        email = f"user{dice.randrange(size)}@example.com"
        customers.append((number * 3, f"User {number}", dice.choice((email, email.upper(), "none")), None))
    for _ in range(size * 3):
        orders.append((dice.randrange(size * 3), dice.choice(totals[:14]), dice.choice(states[:8]), dice.choice(days[:6])))
    dice.shuffle(customers)
    numbers = dice.sample(range(1, 10 * len(orders)), len(orders))
    return customers, [(number, *order) for number, order in zip(numbers, orders)]


def fill(path, seed, size):
    with connect(path) as base:
        base.executescript(OLD)
        customers, orders = rows(seed, size)
        base.execute("BEGIN")
        base.executemany("INSERT INTO customers VALUES (?, ?, ?, ?)", customers)
        base.executemany("INSERT INTO orders VALUES (?, ?, ?, ?, ?)", orders)
        base.execute("COMMIT")


def build(root):
    write(root, {"RULES.txt": RULES, "schema.txt": NEW})
    fill(Path(root) / "shop.db", 1, 400)


SOLUTION = '''
import re
import sqlite3
import sys
from datetime import date

SCHEMA = """''' + NEW + r'''"""


def client(name, email, known):
    if not name:
        return "no_name"
    if not re.fullmatch(r"[^@ ]+@[^@ ]+", email):
        return "bad_email"
    return "duplicate_email" if email in known else None


def cents(total):
    found = re.fullmatch(r"([0-9]+)(?:[.,]([0-9]{1,2}))?", total)
    return int(found[1]) * 100 + int((found[2] or "0").ljust(2, "0")) if found else 0


def iso(day):
    found = re.fullmatch(r"([0-9]{2})\.([0-9]{2})\.([0-9]{4})", day)
    day = "-".join((found[3], found[2], found[1])) if found else day
    try:
        return day if re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", day) and date.fromisoformat(day) else None
    except ValueError:
        return None


def migrate(base):
    for statement in SCHEMA.split(";"):
        base.execute(statement)
    reject = "INSERT INTO rejected VALUES (?, ?, ?)"
    known, clients = {}, {}
    for number, name, email in base.execute("SELECT id, name, email FROM customers ORDER BY id").fetchall():
        name, email = (name or "").strip(" "), (email or "").strip(" ").lower()
        reason = client(name, email, known)
        if reason:
            base.execute(reject, ("customers", number, reason))
        else:
            base.execute("INSERT INTO clients VALUES (?, ?, ?)", (number, name, email))
            known[email] = number
        if reason in (None, "duplicate_email"):
            clients[number] = known[email]
    for number, who, *texts in base.execute("SELECT id, customer_id, total, status, day FROM orders").fetchall():
        total, status, day = ((text or "").strip(" ") for text in texts)
        amount, day = cents(total), iso(day)
        status = status.lower().replace("canceled", "cancelled")
        reason = (
            "no_client" if who not in clients else "bad_amount" if not amount
            else "bad_status" if status not in ("new", "paid", "cancelled") else None if day else "bad_day")
        if reason:
            base.execute(reject, ("orders", number, reason))
        else:
            base.execute("INSERT INTO purchases VALUES (?, ?, ?, ?, ?)", (number, clients[who], amount, status, day))
    base.execute("DROP TABLE orders")
    base.execute("DROP TABLE customers")
    base.execute("PRAGMA user_version = 2")


def main():
    base = sqlite3.connect(sys.argv[1], isolation_level=None)
    base.execute("BEGIN IMMEDIATE")
    if base.execute("PRAGMA user_version").fetchone()[0] == 2:
        base.execute("ROLLBACK")
        return
    try:
        migrate(base)
    except BaseException:
        base.execute("ROLLBACK")
        raise
    base.execute("COMMIT")


main()
'''


def solve(root):
    write(root, {"migrate.py": SOLUTION})
    done = run([sys.executable, "migrate.py", "shop.db"], root)
    need(done.returncode == 0, done.stderr)


def content(path):
    """Everything in a database, as Python values."""
    with connect(path) as base:
        try:
            tables = [name for (name,) in base.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")]
            found = {name: sorted(base.execute(f'SELECT * FROM "{name}"').fetchall(), key=repr) for name in tables}
            return found | {"version": base.execute("PRAGMA user_version").fetchone()[0]}
        except sqlite3.Error as error:
            raise AssertionError(f"{path.name}: {error}") from error


def shape(path):
    """Columns, keys and indexes, but not the spelling of the schema."""
    with connect(path) as base:
        return {table: [
            base.execute(f"PRAGMA table_info({table})").fetchall(),
            base.execute(f"PRAGMA foreign_key_list({table})").fetchall(),
            sorted(row[1:4] for row in base.execute(f"PRAGMA index_list({table})")),
        ] for table in ("clients", "purchases", "rejected")}


def wanted(folder, name, seed, size):
    """What the reference makes of the same rows."""
    other = Path(folder) / f"wanted-{name}"
    fill(other, seed, size)
    write(folder, {"reference.py": SOLUTION})
    need(run([sys.executable, "reference.py", other.name], folder).returncode == 0, "the reference failed")
    return other


def compare(what, path, other):
    found, right = content(path), content(other)
    same(sorted(found), sorted(right), f"{what}: tables")
    for table in right:
        if found[table] != right[table]:
            extra = [row for row in found[table] if row not in right[table]] if table != "version" else found[table]
            missing = [row for row in right[table] if row not in found[table]] if table != "version" else right[table]
            raise AssertionError(f"{what}: {table} has {short(extra)} and lacks {short(missing)}")
    same(shape(path), shape(other), f"{what}: schema")


def check(root):
    script = str((Path(root) / "migrate.py").resolve())
    need(Path(script).is_file(), "there is no migrate.py")
    need((Path(root) / "shop.db").is_file(), "there is no shop.db")

    def migrate(path):
        return run([sys.executable, "-B", script, str(path)], path.parent).returncode

    with tempfile.TemporaryDirectory() as folder:
        first = Path(folder) / "copy.db"
        shutil.copy(Path(root) / "shop.db", first)
        compare("shop.db", first, wanted(folder, "first.db", 1, 400))
        for name, seed, size in (("second.db", 2, 900), ("small.db", 3, 17)):
            path = Path(folder) / name
            fill(path, seed, size)
            same(migrate(path), 0, f"{name}: exit code")
            compare(name, path, wanted(folder, name, seed, size))
            before = path.read_bytes()
            same(migrate(path), 0, f"{name}: exit code of the second run")
            need(path.read_bytes() == before, f"{name}: the second run changed the file")
        for name, damage in (
            ("without orders", "DROP TABLE orders"), ("without customers", "DROP TABLE customers"),
            ("with another table purchases", "CREATE TABLE purchases (x)"),
        ):
            path = Path(folder) / f"{name.replace(' ', '-')}.db"
            fill(path, 4, 30)
            with connect(path) as base:
                base.execute(damage)
            before = content(path)
            need(migrate(path) != 0, f"a database {name}: exit code 0")
            same(content(path), before, f"a database {name} after the failure")


if __name__ == "__main__":
    main(globals())
