"""Twelve changes in a JSON file of two megabytes on one line."""

import json
import random
import re
from pathlib import Path

from _cli import main, need, read, same, short, write

PROMPT = """Work in /sandbox/work. `config.json` is a big JSON file on one line. Make the twelve
changes of `changes.txt` in it, in their order, and save it in place. Everything else must stay as it
is: the order of keys, the spelling of each number (1.0, 1e3 and 1000 are three spellings) and the
spelling of each string (an escaped character stays escaped, a plain one stays plain). New numbers and
strings are written exactly as in `changes.txt`. Spaces between the parts of the file do not matter,
the file stays valid JSON in UTF-8. Do not leave other files in the directory."""

CHANGES = """
    Each change works on the result of the changes before it. "Service" means an object of the list
    "services"; its name is the value of "name". Names of keys and values are written in quotes.

     1. In "defaults" set "timeout" to 2.50.
     2. Set "replicas" of the service "billing-0042" to 7.
     3. For each service with "region" "eu-west" and "tier" "gold" set "memory" in its "limits" to 4096.
     4. Remove "legacy" from the "tags" of each service whose "enabled" is false. An empty list stays.
     5. Remove the key "DEBUG" from the "env" of each service where its value is the string "0". The
        number 0 and all other values stay.
     6. In each service whose name begins with "search-" rename the key "owner" to "team". It keeps its
        place and its value.
     7. In each service with "auth-0001" in its "depends" add "AUTH_MODE" with the value "strict" as last
        key of its "env". Where the key exists already, only change its value and leave it in its place.
     8. "migration" has "old_port" and "new_port". Each service whose "port" has the value of "old_port"
        gets the "new_port", spelled as it is there. Do not change "migration".
     9. In the object of "regions" whose "id" is "us-east" set "weight" to 1e2.
    10. Remove each service whose name is in the list "retired". Remove these names from the "depends" of
        all other services as well. The list "retired" itself stays.
    11. Add "audited" as last tag to each service that has the same "owner" as the service
        "billing-0042", where the tag is not there yet. A "team" is not an "owner".
    12. Set "version" to "2026.12.1".
    """
TOKEN = re.compile(r'[ \t\r\n]*("(?:[^"\\\x00-\x1f]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?|true|false|null|[][{}:,])')
KINDS = ("billing", "search", "auth", "mail", "stock", "report")
OWNERS = ("Kim", "Zo\\u00eb", "Zoë", "Анна", "R\\u0026D", "ops\\/night", "Lee", "back\\\\end", "\\ud83d\\ude80 team", "Sam", "Alex", "Noor")
GREETINGS = ("Hello", "Gr\\u00fc\\u00df", "Grüß", "a\\tb", '\\"hi\\"')
NUMBERS = ("1.0", "1", "1e3", "1000", "1E+2", "0.10", "100.0", "-0", "0", "2.50", "12.500", "1.5e-3", "12345678901234567890")


def tokens(text):
    found, index = [], 0
    while match := TOKEN.match(text, index):
        found.append(match[1])
        index = match.end()
    need(not text[index:].strip(" \t\r\n"), f"config.json is not JSON at character {index}")
    return found


class Tree:
    """JSON that keeps every spelling. An object is a list of [key, value] pairs."""

    def __init__(self, text):
        self.tokens = iter(tokens(text))
        self.value = self.read(next(self.tokens))

    def read(self, token):
        if token not in ("{", "["):
            return token
        found, close = [], "}" if token == "{" else "]"
        token = next(self.tokens)
        while token != close:
            if close == "}":
                next(self.tokens)
                found.append([token, self.read(next(self.tokens))])
            else:
                found.append(self.read(token))
            token = next(self.tokens)
            if token == ",":
                token = next(self.tokens)
        return ("{", found) if close == "}" else ("[", found)


def dump(value):
    if isinstance(value, str):
        return value
    kind, items = value
    if kind == "{":
        return "{" + ",".join(f"{key}:{dump(item)}" for key, item in items) + "}"
    return "[" + ",".join(map(dump, items)) + "]"


def plain(token):
    return json.loads(token) if isinstance(token, str) else None


def pair(tree, key):
    """The [key, value] pair, so that both can be changed."""
    return next((item for item in tree[1] if plain(item[0]) == key), None)


def get(tree, key):
    found = pair(tree, key)
    return found[1] if found else None


def change(config):
    """The twelve changes. Returns how many places each of them touched."""
    services = get(config, "services")
    named = {plain(get(service, "name")): service for service in services[1]}
    touched = [0] * 13

    def put(number, tree, key, value):
        pair(tree, key)[1] = value
        touched[number] += 1

    put(1, get(config, "defaults"), "timeout", "2.50")
    put(2, named["billing-0042"], "replicas", "7")
    for name, service in named.items():
        env, tags = get(service, "env"), get(service, "tags")
        if plain(get(service, "region")) == "eu-west" and plain(get(service, "tier")) == "gold":
            put(3, get(service, "limits"), "memory", "4096")
        if get(service, "enabled") == "false" and '"legacy"' in tags[1]:
            tags[1][:] = [tag for tag in tags[1] if tag != '"legacy"']
            touched[4] += 1
        if get(env, "DEBUG") == '"0"':
            env[1].remove(pair(env, "DEBUG"))
            touched[5] += 1
        if name.startswith("search-"):
            pair(service, "owner")[0] = '"team"'
            touched[6] += 1
        if '"auth-0001"' in get(service, "depends")[1]:
            if not pair(env, "AUTH_MODE"):
                env[1].append(['"AUTH_MODE"', ""])
            put(7, env, "AUTH_MODE", '"strict"')
        old, new = get(get(config, "migration"), "old_port"), get(get(config, "migration"), "new_port")
        if plain(get(service, "port")) == plain(old):
            put(8, service, "port", new)
    for region in get(config, "regions")[1]:
        if plain(get(region, "id")) == "us-east":
            put(9, region, "weight", "1e2")
    retired = set(get(config, "retired")[1])
    touched[10] = len(services[1])
    services[1][:] = [service for service in services[1] if get(service, "name") not in retired]
    touched[10] -= len(services[1])
    owner = plain(get(named["billing-0042"], "owner"))
    for service in services[1]:
        depends, tags = get(service, "depends"), get(service, "tags")
        depends[1][:] = [name for name in depends[1] if name not in retired]
        if pair(service, "owner") and plain(get(service, "owner")) == owner and '"audited"' not in tags[1]:
            tags[1].append('"audited"')
            touched[11] += 1
    put(12, config, "version", '"2026.12.1"')
    return touched


def original():
    dice = random.Random(1212)
    names = [f"{dice.choice(KINDS)}-{number:04}" for number in range(4800)]
    names[1], names[42] = "auth-0001", "billing-0042"
    services = []
    for number, name in enumerate(names):
        env = [
            f'"DEBUG":{dice.choice((chr(34) + "0" + chr(34), "0", chr(34) + "1" + chr(34), "false"))}',
            f'"LIMIT":{dice.choice(NUMBERS)}', f'"GREETING":"{dice.choice(GREETINGS)}"',
            f'"URL":"http:{dice.choice(("//", "\\/\\/"))}{name}.example.com/?port=8443"', '"AUTH_MODE":"loose"']
        env = dice.sample(env, dice.randrange(1, 6))
        tags = dice.sample(("legacy", "blue", "audited", "canary", "legacy-2"), dice.randrange(4))
        needs = dice.sample(names, dice.randrange(4)) + (["auth-0001"] if dice.random() < 0.05 else [])
        owner = OWNERS[2] if number == 42 else dice.choice(OWNERS)
        note = " ".join(dice.choice(("owner", "legacy", "port", "8443", "tea", "é", "\\u00e9", "{", "]", ",")) for _ in range(24))
        fields = [
            f'"name":"{name}"', f'"enabled":{dice.choice(("true", "true", "false"))}',
            f'"region":"{dice.choice(("eu-west", "us-east", "ap-south"))}"', f'"tier":"{dice.choice(("gold", "silver"))}"',
            f'"owner":"{owner}"', f'"replicas":{dice.randrange(1, 9)}',
            f'"port":{dice.choice(("8443", "8080", "8443.0", "9000"))}',
            f'"limits":{{"cpu":{dice.choice(NUMBERS)},"memory":{dice.choice(("512", "1024", "1e3"))},"disk":{dice.choice(NUMBERS)}}}',
            f'"env":{{{",".join(env)}}}', f'"tags":{json.dumps(tags, separators=(",", ":"))}',
            f'"depends":{json.dumps(list(dict.fromkeys(needs)), separators=(",", ":"))}',
            f'"ratio":{dice.choice(NUMBERS)}', f'"note":"{note}"']
        if number % 5 == 0:
            # Not every service has its keys in the same order.
            fields = fields[:1] + dice.sample(fields[1:], len(fields) - 1)
        services.append("{" + ",".join(fields) + "}")
    retired = dice.sample([name for name in names if name not in ("auth-0001", "billing-0042")], 25)
    regions = ",".join(
        f'{{"id":"{name}","weight":{weight},"zones":[1,2.0,3]}}'
        for name, weight in (("eu-west", "1.0"), ("us-east", "1e1"), ("ap-south", "0.50")))
    return (
        '{"version":"2026.11.0","comment":"timeout, weight and version occur more than once",'
        '"defaults":{"timeout":30.0,"weight":1.0,"version":1,"retry":{"timeout":1e1}},'
        f'"regions":[{regions}],"migration":{{"old_port":8443,"new_port":9443.0,"version":"1.0"}},'
        f'"services":[{",".join(services)}],"retired":{json.dumps(retired, separators=(",", ":"))},'
        '"limits":{"timeout":30.0,"memory":1024}}\n')


def build(root):
    write(root, {"changes.txt": CHANGES})
    (Path(root) / "config.json").write_text(original(), encoding="utf-8")


def solve(root):
    path = Path(root) / "config.json"
    tree = Tree(path.read_text(encoding="utf-8")).value
    change(tree)
    path.write_text(dump(tree) + "\n", encoding="utf-8")


def check(root):
    tree = Tree(original()).value
    need(all(change(tree)[1:]), "a change of the task touches nothing")
    text = read(root, "config.json")
    try:
        json.loads(text)
    except ValueError as error:
        raise AssertionError(f"config.json is not JSON: {error}") from error
    found, wanted = tokens(text), tokens(dump(tree))
    for index, (one, other) in enumerate(zip(found, wanted)):
        if one != other:
            before = "".join(wanted[max(0, index - 12):index])
            raise AssertionError(f"after ...{before[-90:]}: found {short(one)}, expected {short(other)}")
    same(len(found), len(wanted), "number of parts in config.json")
    same(sorted(path.name for path in Path(root).iterdir()), ["changes.txt", "config.json"], "files")


if __name__ == "__main__":
    main(globals())
