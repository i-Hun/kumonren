"""Airflow takes the access tokens of the company's OpenID provider, such as Keycloak.

A person who signed in once works in Airflow through its API as themselves, with the
roles that they have there. One file for Airflow 2 and 3, in the plugins folder:

    [company_token]
    issuer = https://keycloak.example/realms/company
    # Who the token is for: the provider puts it into `aud`.
    audience = airflow
    # Whose tokens are taken, by `azp`, between commas. Name no client of another use:
    # each of them could act in Airflow as anyone who signs in there.
    clients = kumoren-airflow
    # Which claim is the name of the person in Airflow. This is the default.
    username_claim = preferred_username

Airflow 2 also needs `company_token` first in the list of `[api] auth_backends`.

In Airflow 2, and in Airflow 3 with `FabAuthManager`, a person has to have opened
Airflow once: that sign-in makes the account and gives the roles, and nothing here
changes either. With `KeycloakAuthManager` Keycloak decides on each call, and only
for a client with a secret. So its client of Airflow needs "Standard token exchange".
"""

import logging
from functools import cache, wraps

import jwt
import requests

import airflow
from airflow.configuration import conf
from airflow.plugins_manager import AirflowPlugin

# Only signatures that need the key of the provider.
ALGORITHMS = ["RS256", "RS384", "RS512", "PS256", "PS384", "PS512", "ES256", "ES384", "ES512"]
NO_ACCOUNT = "Open Airflow once to get an account"
NO_ANSWER = "The company's provider gives no answer"
SILENT = (requests.RequestException, jwt.PyJWKClientConnectionError)

log = logging.getLogger(__name__)


def setting(name, fallback=None):
    return conf.get("company_token", name, fallback=fallback)


@cache
def provider(issuer):
    answer = requests.get(f"{issuer}/.well-known/openid-configuration", timeout=10)
    answer.raise_for_status()
    return answer.json()


@cache
def signing_keys(issuer):
    return jwt.PyJWKClient(provider(issuer)["jwks_uri"])


def company_token(authorization):
    """The token of a header when it says that the company's provider gave it, or None:
    another way to sign in may know what the header is."""
    issuer = setting("issuer")
    kind, _, token = (authorization or "").partition(" ")
    token = token.strip()
    try:
        claims = jwt.decode(token, options={"verify_signature": False})
    except jwt.PyJWTError:
        return None
    ours = issuer and claims.get("iss") == issuer
    return token if ours and kind.lower() == "bearer" else None


def person(token):
    """The claims of a token that Airflow may take. Raises one of `SILENT`, or
    `jwt.PyJWTError`."""
    issuer = setting("issuer")
    key = signing_keys(issuer).get_signing_key_from_jwt(token).key
    claims = jwt.decode(token, key, algorithms=ALGORITHMS, issuer=issuer,
                        audience=setting("audience"), options={"require": ["exp", "aud", "iss"]})
    clients = [name.strip() for name in setting("clients", "").split(",")]
    if not claims.get("azp") or claims["azp"] not in clients:
        raise jwt.InvalidTokenError("The token is of another client")
    if not username(claims):
        raise jwt.InvalidTokenError("The token has no name of the person")
    return claims


def username(claims):
    return claims.get(setting("username_claim", "preferred_username"))


# Airflow 2: a backend of `[api] auth_backends`.


def init_app(_):
    """Airflow calls it at the start."""


def requires_authentication(function):
    from flask import Response, current_app, request
    from flask_login import login_user

    def refused(why):
        return Response(why, 401, {"WWW-Authenticate": "Bearer"})

    @wraps(function)
    def decorated(*args, **kwargs):
        token = company_token(request.headers.get("Authorization"))
        if not token:
            return refused("Unauthorized")
        try:
            claims = person(token)
        except SILENT as error:
            log.warning("%s: %s", NO_ANSWER, error)
            return refused(NO_ANSWER)
        except jwt.PyJWTError as error:
            return refused(str(error))
        user = current_app.appbuilder.sm.find_user(username=username(claims))
        if not user or not user.is_active:
            return refused(NO_ACCOUNT)
        login_user(user, remember=False)
        return function(*args, **kwargs)

    return decorated


# Airflow 3: its API takes only tokens of its own, so this puts one in the place of
# the company's, also for the plugins that Airflow serves.


def own_token(token):
    from airflow.api_fastapi.app import get_auth_manager

    claims = person(token)
    manager = get_auth_manager()
    if type(manager).__name__ == "KeycloakAuthManager":
        return keycloak_token(manager, claims, token)
    return fab_token(manager, claims)


def fab_token(manager, claims):
    from sqlalchemy import select

    from airflow.providers.fab.auth_manager.models import User
    from airflow.utils.session import create_session

    with create_session() as session:
        found = select(User).where(User.username == username(claims))
        user = session.scalars(found).unique().one_or_none()
        if not user or not user.is_active:
            raise jwt.InvalidTokenError(NO_ACCOUNT)
        return manager.generate_jwt(user, expiration_time_in_seconds=600)


def keycloak_token(manager, claims, token):
    """Airflow's own client gets its token of the same person from Keycloak."""
    from airflow.providers.keycloak.auth_manager.user import KeycloakAuthManagerUser

    client = [conf.get("keycloak_auth_manager", name) for name in ("client_id", "client_secret")]
    answer = requests.post(provider(claims["iss"])["token_endpoint"], auth=tuple(client), timeout=10, data={
        "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
        "subject_token_type": "urn:ietf:params:oauth:token-type:access_token",
        "subject_token": token,
    })
    if not answer.ok:
        raise requests.HTTPError(f"no token of Airflow's client: {answer.text}")
    return manager.generate_api_jwt(KeycloakAuthManagerUser(
        user_id=claims["sub"], name=username(claims),
        access_token=answer.json()["access_token"], refresh_token=None))


class CompanyTokenMiddleware:
    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        from starlette.concurrency import run_in_threadpool
        from starlette.datastructures import MutableHeaders
        from starlette.responses import JSONResponse

        async def refused(status, why):
            await JSONResponse({"detail": why}, status)(scope, receive, send)

        if scope["type"] == "http":
            scope = {**scope, "headers": list(scope["headers"])}
            headers = MutableHeaders(scope=scope)
            if token := company_token(headers.get("authorization")):
                try:
                    headers["authorization"] = f"Bearer {await run_in_threadpool(own_token, token)}"
                except SILENT as error:
                    log.warning("%s: %s", NO_ANSWER, error)
                    return await refused(503, NO_ANSWER)
                except jwt.PyJWTError as error:
                    return await refused(401, str(error))
        await self.app(scope, receive, send)


class CompanyTokenPlugin(AirflowPlugin):
    name = "company_token"
    if not airflow.__version__.startswith("2."):
        fastapi_root_middlewares = [{"name": name, "middleware": CompanyTokenMiddleware}]
