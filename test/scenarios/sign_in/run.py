#!/usr/bin/env python3
"""Sign-in of people of a company at a real Keycloak, and at a provider that lies.

Criteria of #55 and #225: sign-in against a real server, access that was taken away
ends an open session, and work without a browser starts only while the server still
knows the person. Criterion of #222: the callback path is a setting. Of #226: an MCP
server gets the key of the person who asks. The unit tests of packages/people and
apps/hub cover the rest.
"""

import json
import re
import secrets
import subprocess
import urllib.parse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import keys
import liar
from stack import HUB, KEYCLOAK, Browser, Stack, check, same

PASSWORDS = {name: secrets.token_hex(16) for name in ("ada", "bob", "eve")}
CHART = Path(__file__).resolve().parents[3] / "deploy/helm/kumonren"
CALLBACK = "KUMONREN_OIDC_CALLBACK_PATH"


def realm(client_secret):
    person = lambda name: {
        "username": name, "enabled": True, "emailVerified": True,
        "firstName": name.capitalize(), "lastName": "Example",
        "email": f"{name}@example.test",
        # Keycloak gives new accounts this role, and imported ones only by name.
        "realmRoles": ["offline_access"],
        "credentials": [{"type": "password", "value": PASSWORDS[name], "temporary": False}],
    }
    return {
        "realm": "acme", "enabled": True, "sslRequired": "all",
        # The strictest setting: each refresh token works once.
        "revokeRefreshToken": True, "refreshTokenMaxReuse": 0,
        "clients": [{
            "clientId": "kumonren", "secret": client_secret, "publicClient": False,
            "standardFlowEnabled": True, "directAccessGrantsEnabled": False,
            "redirectUris": [f"{HUB}/auth/callback", f"{HUB}/oauth2/callback"],
            "attributes": {"pkce.code.challenge.method": "S256"},
        }, keys.CLIENT],
        "users": [person(name) for name in PASSWORDS],
    }


def query(address):
    return dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(address).query))


def signed_in(stack, name):
    browser = Browser(stack)
    browser.sign_in(name, PASSWORDS[name])
    return browser


def a_person_signs_in(stack):
    ada = Browser(stack)
    same(ada.open(f"{HUB}/").location, "/app/", "the first page")
    same(json.loads(ada.open(f"{HUB}/api/v1/sign-in").text),
         {"kind": "company", "path": "/login/company?to=app",
          "terminal_path": "/login/terminal"}, "only company sign-in")
    back = ada.sign_in("ada", PASSWORDS["ada"])
    me = json.loads(ada.open(f"{HUB}/api/v1/me").text)
    same(me["person"]["name"], "Ada Example", "the person signed in")
    same(stack.sql("select count(*) from people.person where issuer <> 'local'"), ["1"], "people")

    # Again from another browser: the same person, and one more session.
    other = Browser(stack)
    other.sign_in("ada", PASSWORDS["ada"])
    same(stack.sql("select count(*) from people.person where issuer <> 'local'"), ["1"], "people")
    same(stack.sql("select count(*) from people.browser_session"), ["2"], "sessions")
    print("ok: a person signs in at Keycloak and is one person in two browsers")

    ada.open(back).sign_in_failure("start_again", "the same return again")
    other.open(back).sign_in_failure("start_again", "the return in another browser")
    print("ok: a return works once and only in its own browser")
    return ada, other


def a_stolen_code(stack):
    mallory = Browser(stack)
    address = mallory.begin()
    # The hub hands the request to Keycloak itself, so a browser cannot change it.
    same(sorted(query(address)), ["client_id", "request_uri"], "the address of Keycloak")
    # The code of one sign-in in the browser of another: the PKCE verifier differs.
    victim = Browser(stack)
    stolen = query(victim.pass_keycloak(victim.begin(), "bob", PASSWORDS["bob"]))["code"]
    state = query(mallory.pass_keycloak(address, "bob", PASSWORDS["bob"]))["state"]
    reply = mallory.open(f"{HUB}/auth/callback?" + urllib.parse.urlencode(
        {"state": state, "code": stolen}))
    reply.sign_in_failure("refused", "a stolen code")
    same(mallory.is_in(), False, "the browser with the stolen code")

    # The control: the same browser with nothing changed gets in.
    mallory.sign_in("bob", PASSWORDS["bob"])
    same(mallory.is_in(), True, "the control")
    print("ok: a stolen code gives no session")
    return mallory


def a_program_signs_in(stack):
    """ADR-0089: the browser shows the session of a program and keeps none."""
    browser = Browser(stack)
    start = browser.open(f"{HUB}/login/terminal")
    same(start.status, 303, "the start of a sign-in for a terminal")
    shown = browser.open(browser.pass_keycloak(start.location, "eve", PASSWORDS["eve"]))
    same(shown.status, 200, "the page with the code")
    same(browser.is_in(), False, "the browser that signed a program in")

    program = Browser(stack)
    program.cookies["hub.test"] = {"__Host-kumonren": shown.text.split("\n")[2]}
    same(json.loads(program.open(f"{HUB}/api/v1/me").text)["person"]["name"],
         "Eve Example", "the person of the code")
    person = keys.Person(program, "Eve")
    # No message here: a turn that nobody claims would be claimed by a later check.
    person.api("GET", "spend")
    same(program.send("DELETE", f"{HUB}/api/v1/browser-session",
                      more={"x-form-key": person.form_key}).status, 204,
         "the sign-out of the program")
    same(program.is_in(), False, "the program after its sign-out")
    print("ok: a program in a terminal signs in with a code from a browser")


def the_provider_confirms(stack, ada, other):
    for _ in range(2):
        stack.quarter_passes()
        same(ada.is_in(), True, "after a quarter of an hour")
    stack.quarter_passes()
    with ThreadPoolExecutor(10) as pool:
        together = list(pool.map(lambda _: ada.is_in(), range(10)))
    same(together, [True] * 10, "ten requests at once")
    print("ok: Keycloak confirms the person, once for many requests")

    late = Browser(stack)
    back = late.pass_keycloak(late.begin(), "bob", PASSWORDS["bob"])
    stack.compose("restart", "hub")
    stack.until(lambda: ada.is_in() is True, "session after a restart of the hub")
    stack.until(other.ready,
                "settings of Keycloak after a restart of the hub")
    same(late.open(back).status, 303, "a sign-in that began before the restart")
    print("ok: a restart of the hub ends no session and no sign-in")


def a_silent_provider(stack, ada):
    stack.quarter_passes()
    # Not "pause": Keycloak would read the question later and spend the refresh
    # token, and the person would have to sign in again.
    stack.compose("stop", "keycloak")
    try:
        reply = ada.open(f"{HUB}/api/v1/me")
        same((reply.status, json.loads(reply.text)), (503, {"error": "try_again"}),
             "without an answer of Keycloak")
    finally:
        stack.compose("start", "keycloak")
    stack.until(lambda: ada.is_in() is True, "session after the return of Keycloak")
    print("ok: no answer gives no access and ends nothing")


def ask(stack, person, question):
    """Asks in a new conversation with the form key of this browser."""
    keys.Person(person, "Ada").api("POST", f"sessions/{secrets.token_hex(16)}/messages",
                                   {"text": question}, 202)
    # Older than the hub takes without a question to Keycloak.
    stack.sql("update people.person set confirmed_at = confirmed_at - interval '1 hour'")


WORD = ("select confirmed_at > clock_timestamp() - interval '1 minute' "
        "from people.person where name like 'Ada%'")
GRANTS = ("select count(*) from people.background_grant g join people.person p "
          "on p.id = g.person_id where p.name like 'Ada%' and g.sealed is not null")


def work_without_a_browser(stack, ada):
    same(stack.sql(GRANTS), ["1"], "the grant of Ada")
    # A refresh token of Keycloak is a JWT, so it would begin with "eyJ".
    same(stack.sql("select count(*) from people.background_grant "
                   "where position('eyJ'::bytea in sealed) > 0"), ["0"], "open grants")
    before = stack.sql("select md5(sealed) from people.background_grant order by person_id")
    # Twice: each token works once, so the second time needs the one that came back.
    for number in range(2):
        question = f"away-{number}"
        ask(stack, ada, question)
        same(stack.sql(WORD), ["f"], "the word before the claim")
        status, turn = stack.claim()
        same((status, turn and turn["question"]), (200, question), "the claim")
        same(stack.sql(WORD), ["t"], "the word after the claim")
        same(stack.engine(f"{turn['turn_id']}/fail", turn["token"], {"code": "scenario"})[0],
             200, "the end of the turn")
        # The token of the browser is another one, and it still works too.
        stack.quarter_passes()
        same(ada.is_in(), True, "the browser of Ada")
    after = stack.sql("select md5(sealed) from people.background_grant order by person_id")
    check(before != after, "the grant did not change with its token")
    print("ok: the hub asks Keycloak about a person who is away, beside their browser")


def access_is_taken_away(stack, ada, other):
    # Asked while Ada still had access. No browser of hers has met a refusal yet.
    ask(stack, ada, "after the end")
    admin = Browser(stack)
    keycloak = Keycloak(stack, admin)
    keycloak.disable("ada")
    same(stack.claim(), (204, None), "the claim for Ada")
    same(stack.sql(GRANTS), ["0"], "the grant of Ada after the refusal")
    stack.quarter_passes()
    same(ada.is_in(), False, "Ada after Keycloak disabled the account")
    same(ada.open(f"{HUB}/api/v1/sessions/any").status, 401, "a conversation of Ada")
    same(other.is_in(), False, "the other browser of Ada")
    same(stack.sql("select confirmed_at is null from people.person where name like 'Ada%'"),
         ["t"], "the word of the provider for work without a browser")
    print("ok: a person removed at Keycloak starts nothing and is out of the open sessions")


class Keycloak:
    """The administration of the realm."""

    def __init__(self, stack, browser):
        self.stack = stack
        reply = browser.open(
            f"{KEYCLOAK}/realms/master/protocol/openid-connect/token",
            {"grant_type": "password", "client_id": "admin-cli", "username": "admin",
             "password": stack.settings["SCENARIO_ADMIN_PASSWORD"]})
        same(reply.status, 200, "the sign-in of the administrator")
        self.token = json.loads(reply.text)["access_token"]

    def call(self, method, path, body=None):
        connection = self.stack.connect("keycloak.test")
        try:
            connection.request(
                method, f"/admin/realms/acme/{path}",
                None if body is None else json.dumps(body),
                {"authorization": f"Bearer {self.token}", "content-type": "application/json"})
            response = connection.getresponse()
            text = response.read()
            check(response.status < 300, f"{method} {path}: {response.status}")
            return json.loads(text) if text else None
        finally:
            connection.close()

    def disable(self, name):
        [person] = self.call("GET", f"users?username={name}&exact=true")
        self.call("PUT", f"users/{person['id']}", person | {"enabled": False})

    def end_sessions(self, name):
        [person] = self.call("GET", f"users?username={name}&exact=true")
        self.call("POST", f"users/{person['id']}/logout")


def sign_out(stack, bob):
    stolen = dict(bob.cookies["hub.test"])
    key = keys.Person(bob, "Bob").form_key
    url = f"{HUB}/api/v1/browser-session"
    same(bob.send("DELETE", url, more={"x-form-key": "wrong"}).status, 403, "a foreign form")
    same(bob.is_in(), True, "after a foreign form")
    same(bob.send("DELETE", url, more={"x-form-key": key}).status, 204, "sign-out")
    same(bob.is_in(), False, "after the sign-out")
    bob.cookies["hub.test"] = stolen
    same(bob.is_in(), False, "the old cookie")
    print("ok: sign-out ends the session, also for a copy of the cookie")


def nothing_secret_is_logged(stack, backs):
    logs = stack.compose("logs", "--no-color", "hub")
    check("sign-in refused by the provider" in logs, "the log does not name the refusals")
    words = [stack.settings[name] for name in (
        "KUMONREN_OIDC_CLIENT_SECRET", "KUMONREN_GRANT_SECRET", "KUMONREN_MATTERMOST_TOKEN")]
    words += ["eyJ", "set-cookie"]
    words += [query(back)["code"] for back in backs]
    for number, word in enumerate(words):
        check(word not in logs, f"secret {number} is in the log")
    print("ok: the log has no token, code, cookie or client secret")


def the_installation_shuts_a_person_out(stack, bob):
    command = lambda *words: stack.compose(
        "exec", "--no-TTY", "hub", "/app/entrypoint.sh", "run", *words)
    [line] = [line for line in command("people").splitlines() if '"Bob Example"' in line]
    person = line.split()[0]
    command("administrator", person)
    same(stack.sql("select person, role from rights.role_change where scope = 'company'"),
         [f"{person}|lead"], "the administrator")
    same(bob.is_in(), True, "the administrator in the browser")
    command("disable", person)
    same(bob.is_in(), False, "Bob after the command")
    same(stack.sql("select role is null from rights.role_change order by change desc limit 1"),
         ["t"], "the role of Bob")
    print("ok: a command names the administrator, and another one shuts them out")


def callback_path_in_the_chart(stack, path):
    """What the chart gives the hub for this `hub.signIn.callbackPath`."""
    values = {
        "issuer": stack.settings["KUMONREN_OIDC_ISSUER"],
        "clientId": stack.settings["KUMONREN_OIDC_CLIENT_ID"],
        "publicUrl": stack.settings["KUMONREN_PUBLIC_URL"],
        "callbackPath": path,
    }
    command = ["helm", "template", "kumonren", str(CHART), "--kube-version", "1.32.1",
               "--show-only", "templates/hub.yaml"]
    for name, value in values.items():
        command += ["--set", f"hub.signIn.{name}={value}"]
    text = subprocess.run(command, check=True, text=True, stdout=subprocess.PIPE).stdout
    found = re.search(rf'name: {CALLBACK}, value: "([^"]*)"', text)
    check(found, f"the chart does not set {CALLBACK}")
    return found[1]


def another_callback_path(stack):
    path = callback_path_in_the_chart(stack, "/oauth2/callback")
    same(path, "/oauth2/callback", "the callback path in the chart")
    stack.settings[CALLBACK] = path
    stack.compose("up", "--detach", "--wait", "hub")
    eve = Browser(stack)
    stack.until(eve.ready,
                "settings of Keycloak in the hub with another callback path")
    back = eve.sign_in("eve", PASSWORDS["eve"])
    check(back.startswith(f"{HUB}/oauth2/callback?"), "Keycloak sent Eve to another address")
    same(eve.is_in(), True, "Eve")
    same(eve.open(f"{HUB}/auth/callback").status, 404, "the default callback path")

    stack.settings[CALLBACK] = "/login/company"
    try:
        # With a limit of time, or a hub that does start would run for ever.
        stack.compose("run", "--rm", "--no-TTY", "--no-deps", "--entrypoint", "timeout",
                      "hub", "60", "/app/entrypoint.sh", "run")
    except RuntimeError as error:
        check(f"{CALLBACK} is a path that the hub already serves" in str(error),
              f"the hub stopped for another reason: {error}")
    else:
        raise AssertionError("the hub started with a callback path that it serves")
    finally:
        # The next start of the hub has the default again.
        del stack.settings[CALLBACK]
    print("ok: the chart sets another callback path, and a path of the hub stops the start")


def main():
    with Stack(realm) as stack:
        browser = Browser(stack)
        stack.until(
            lambda: browser.open(f"{KEYCLOAK}/realms/acme").status == 200, "Keycloak")
        stack.until(browser.ready,
                    "settings of Keycloak in the hub")
        ada, other = a_person_signs_in(stack)
        bob = a_stolen_code(stack)
        a_program_signs_in(stack)
        the_provider_confirms(stack, ada, other)
        a_silent_provider(stack, ada)
        keys.scenario(stack, ada, bob, lambda: signed_in(stack, "eve"),
                      lambda name: Keycloak(stack, Browser(stack)).end_sessions(name))
        work_without_a_browser(stack, ada)
        access_is_taken_away(stack, ada, other)
        # Bob was there all the time and nobody touched him.
        same(bob.is_in(), True, "Bob")
        sign_out(stack, bob)
        code = bob.sign_in("bob", PASSWORDS["bob"])
        nothing_secret_is_logged(stack, [code])
        the_installation_shuts_a_person_out(stack, bob)
        another_callback_path(stack)
        liar.scenario(stack)


if __name__ == "__main__":
    main()
