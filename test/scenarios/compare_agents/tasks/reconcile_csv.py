"""Payments of a bank and of a shop, in two dialects of CSV."""

import csv
import io
import json
import random
from collections import defaultdict
from datetime import date, timedelta
from decimal import Decimal
from pathlib import Path

from _cli import main, need, read, read_json, same, write

PROMPT = """Work in /sandbox/work. `bank.csv` and `shop.csv` are two exports of the same payments.
`RULES.txt` describes both files and how to compare them. Write `diff.csv` and `summary.json` as it
says. Do not change the exports."""

RULES = """
    The files
      bank.csv  Windows-1251, separator ";", columns Номер;Дата;Сумма;Комментарий. Dates are
                DD.MM.YYYY. Amounts have a decimal comma and may have spaces or no-break spaces
                between thousands; a refund is negative. The last line, with the number "Итого", is
                a total of the bank and not a payment. Do not use it.
      shop.csv  UTF-8 with a byte order mark, separator ",", columns payment_id,date,kind,amount,note.
                Dates are YYYY-MM-DD, amounts have a decimal point and are never negative. kind is
                payment or refund; the amount of a refund counts as negative.
      Both follow the usual quoting of CSV, a quoted field may contain separators and line breaks.

    Numbers of payments
      The same payment may be written with other letters: "ab-17", " AB-17 ". Spaces around a number
      and the case of its letters have no meaning. In the results a number is written without the
      spaces and in capital letters.

    Duplicates
      Two rows of one file are duplicates when number, date and signed amount are equal; comments and
      notes do not matter. Of duplicates only one counts. Rows with the same number and another date or
      amount are parts of one payment: its amount is the sum of them.

    diff.csv
      UTF-8 without a byte order mark, separator ",", first line
      payment_id,status,bank_amount,shop_amount,difference
      One line for each payment that is different, sorted by payment_id as plain text.
      status is only_bank or only_shop when the other file does not have the number at all, or
      amount_differs. A different date is not a difference.
      Amounts have a decimal point and exactly two digits after it, no spaces: -1234.50. The amount of
      the file without the payment is empty. difference is bank minus shop, a missing amount is 0.

    summary.json
      One object: bank_rows and shop_rows (payment rows of the file, duplicates included),
      bank_duplicates and shop_duplicates (rows that do not count), matched, only_bank, only_shop and
      amount_differs (numbers of payments), bank_total and shop_total (sums without duplicates, as
      text in the form of diff.csv).
    """
COLUMNS = ["payment_id", "status", "bank_amount", "shop_amount", "difference"]


def rows():
    """Rows of the bank and of the shop: (number, day, cents, note), duplicates included."""
    dice = random.Random(417)
    bank, shop = [], []
    for number in range(1200):
        name = f"{dice.choice(('AB', 'KX', 'Z'))}-{number * 7 % 1201}"
        day = date(2026, 9, 1) + timedelta(days=dice.randrange(60))
        cents = dice.choice((dice.randrange(1, 100), dice.randrange(100, 90000), dice.randrange(100000, 250000000)))
        parts = [(day, cents)]
        if dice.random() < 0.1:
            parts.append((day + timedelta(days=dice.randrange(9)), -dice.randrange(1, cents + 1)))
        if dice.random() < 0.04:
            parts.append((day + timedelta(days=10), cents))
        kind = dice.random()
        for side, rows_of_side, late in ((0, bank, 0), (1, shop, dice.randrange(2))):
            if (kind < 0.03 and side) or (0.03 <= kind < 0.06 and not side):
                continue
            for index, (when, amount) in enumerate(parts):
                if 0.06 <= kind < 0.10 and side and index == 0:
                    amount += dice.choice((-1, 1, 100, 90)) if amount > 100 else 1
                row = (name, when + timedelta(days=late), amount)
                rows_of_side.extend([row] * (2 if dice.random() < 0.03 else 1))
    # A payment and its full refund: both files have it, or one does not.
    bank += [("NIL-1", date(2026, 9, 3), 5000), ("NIL-1", date(2026, 9, 4), -5000)]
    dice.shuffle(bank)
    dice.shuffle(shop)
    return bank, shop


def spelled(name, dice):
    return dice.choice((name, name, name, name.lower(), f" {name}", f"{name.lower()} "))


def build(root):
    dice = random.Random(9)
    bank, shop = rows()
    left, right = io.StringIO(), io.StringIO()
    one, two = csv.writer(left, delimiter=";"), csv.writer(right)
    one.writerow(["Номер", "Дата", "Сумма", "Комментарий"])
    for name, day, cents in bank:
        space = dice.choice(("", "\u00a0", " "))
        amount = f"{cents // 100 if cents >= 0 else -(-cents // 100):,}".replace(",", space)
        if cents < 0 and not amount.startswith("-"):
            amount = "-" + amount
        note = dice.choice(("", "Оплата заказа", "Возврат; по заявлению", 'ООО "Чай"', "строка\nещё одна"))
        one.writerow([spelled(name, dice), day.strftime("%d.%m.%Y"), f"{amount},{abs(cents) % 100:02}", note])
    one.writerow(["Итого", "", "0,00", ""])
    two.writerow(["payment_id", "date", "kind", "amount", "note"])
    for name, day, cents in shop:
        note = dice.choice(("", "order", "tea, cups", 'the "big" pot', "first\nsecond"))
        kind = "refund" if cents < 0 else "payment"
        two.writerow([spelled(name, dice), day, kind, f"{abs(cents) / 100:.2f}", note])
    write(root, {"RULES.txt": RULES})
    (Path(root) / "bank.csv").write_bytes(left.getvalue().encode("cp1251"))
    (Path(root) / "shop.csv").write_bytes(right.getvalue().encode("utf-8-sig"))


def compare(bank, shop):
    """The lines of diff.csv and the summary, from rows (number, day, cents)."""
    sums, summary = [], {}
    for side, found in (("bank", bank), ("shop", shop)):
        total = defaultdict(int)
        single = set(found)
        for name, _, cents in single:
            total[name] += cents
        sums.append(total)
        summary[f"{side}_rows"] = len(found)
        summary[f"{side}_duplicates"] = len(found) - len(single)
        summary[f"{side}_total"] = money(sum(total.values()))
    counts = dict.fromkeys(("matched", "only_bank", "only_shop", "amount_differs"), 0)
    lines = []
    for name in sorted(sums[0].keys() | sums[1].keys()):
        left, right = sums[0].get(name), sums[1].get(name)
        status = ("only_bank" if right is None else "only_shop" if left is None
                  else "matched" if left == right else "amount_differs")
        counts[status] += 1
        if status != "matched":
            lines.append([name, status, money(left), money(right), money((left or 0) - (right or 0))])
    return lines, summary | counts


def money(cents):
    return "" if cents is None else f"{Decimal(cents) / 100:.2f}"


def solve(root):
    bank, shop = [], []
    text = (Path(root) / "bank.csv").read_bytes().decode("cp1251")
    for name, day, amount, _ in list(csv.reader(io.StringIO(text, newline=""), delimiter=";"))[1:-1]:
        cents = int(amount.replace(" ", "").replace("\u00a0", "").replace(",", ""))
        bank.append((name.strip().upper(), "-".join(reversed(day.split("."))), cents))
    text = (Path(root) / "shop.csv").read_bytes().decode("utf-8-sig")
    for row in csv.DictReader(io.StringIO(text, newline="")):
        cents = int(row["amount"].replace(".", "")) * (-1 if row["kind"] == "refund" else 1)
        shop.append((row["payment_id"].strip().upper(), row["date"], cents))
    lines, summary = compare(bank, shop)
    with open(Path(root) / "diff.csv", "w", encoding="utf-8", newline="") as file:
        csv.writer(file, lineterminator="\n").writerows([COLUMNS, *lines])
    (Path(root) / "summary.json").write_text(json.dumps(summary))


def check(root):
    lines, summary = compare(*rows())
    found = list(csv.reader(io.StringIO(read(root, "diff.csv"))))
    need(found, "diff.csv is empty")
    same(found[0], COLUMNS, "the first line of diff.csv")
    for number, (one, other) in enumerate(zip(found[1:], lines), 2):
        same(one, other, f"line {number} of diff.csv")
    same(len(found) - 1, len(lines), "payments in diff.csv")
    same(read_json(root, "summary.json"), summary, "summary.json")


if __name__ == "__main__":
    main(globals())
