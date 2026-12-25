-- Kumonren I2 slice schema: I1 state plus turn_events, cancellations, hub_state
-- (leader epoch); SQL is append-only.
CREATE TABLE principals (
    principal text PRIMARY KEY,
    kind text NOT NULL CHECK (kind IN ('human', 'agent'))
);

CREATE TABLE agents (
    agent_id text PRIMARY KEY,
    principal text NOT NULL REFERENCES principals(principal),
    kind text NOT NULL
);

CREATE TABLE sessions (
    session_id text PRIMARY KEY,
    principal text NOT NULL REFERENCES principals(principal),
    agent_id text NOT NULL REFERENCES agents(agent_id),
    signature text NOT NULL,
    expires_epoch bigint NOT NULL,
    revoked_at timestamptz
);

CREATE TABLE trials (
    trial_id text PRIMARY KEY,
    principal text NOT NULL REFERENCES principals(principal),
    agent_id text NOT NULL REFERENCES agents(agent_id),
    model text NOT NULL,
    state text NOT NULL CHECK (state IN ('running', 'done', 'failed', 'cancelled', 'interrupted')),
    failure text,
    admitted_at timestamptz NOT NULL DEFAULT now(),
    finished_at timestamptz,
    duration_ms bigint
);

CREATE TABLE turns (
    turn_id text PRIMARY KEY,
    trial_id text NOT NULL REFERENCES trials(trial_id),
    jti text NOT NULL UNIQUE,
    claims jsonb NOT NULL,
    state text NOT NULL CHECK (state IN ('running', 'done', 'failed', 'cancelled', 'lost')),
    epoch bigint NOT NULL DEFAULT 1,
    started_at timestamptz NOT NULL DEFAULT now(),
    finished_at timestamptz
);

CREATE TABLE tool_calls (
    call_id text PRIMARY KEY,
    trial_id text NOT NULL REFERENCES trials(trial_id),
    tool text NOT NULL,
    args_digest text NOT NULL,
    status text NOT NULL CHECK (status IN ('ok', 'denied', 'error')),
    result_digest text NOT NULL,
    duration_ms bigint NOT NULL,
    finished_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE budget_counters (
    account text NOT NULL,
    period text NOT NULL,
    "limit" bigint NOT NULL CHECK ("limit" >= 0),
    settled bigint NOT NULL DEFAULT 0 CHECK (settled >= 0),
    reserved bigint NOT NULL DEFAULT 0 CHECK (reserved >= 0),
    CHECK (settled + reserved <= "limit"),
    PRIMARY KEY (account, period)
);

CREATE TABLE holds (
    hold_id text PRIMARY KEY,
    trial_id text NOT NULL REFERENCES trials(trial_id),
    owner text NOT NULL,
    purpose text NOT NULL,
    binding text NOT NULL,
    period text NOT NULL,
    amount bigint NOT NULL CHECK (amount > 0),
    drawn bigint NOT NULL DEFAULT 0 CHECK (drawn >= 0),
    state text NOT NULL CHECK (state IN ('open', 'closed')),
    CHECK (drawn <= amount)
);

CREATE TABLE reservations (
    request_id text PRIMARY KEY,
    trial_id text NOT NULL REFERENCES trials(trial_id),
    hold_id text NOT NULL REFERENCES holds(hold_id),
    model_requested text NOT NULL,
    price_version text NOT NULL CHECK (price_version IN ('p1')),
    input_bound bigint NOT NULL CHECK (input_bound > 0),
    max_tokens bigint NOT NULL CHECK (max_tokens > 0),
    maximum_micro bigint NOT NULL CHECK (maximum_micro > 0),
    state text NOT NULL CHECK (state IN ('open', 'settled', 'released')),
    created_at timestamptz NOT NULL DEFAULT now(),
    settled_at timestamptz,
    CHECK (settled_at IS NULL OR state <> 'open')
);

CREATE TABLE usage (
    request_id text PRIMARY KEY REFERENCES reservations(request_id),
    trial_id text NOT NULL REFERENCES trials(trial_id),
    status text NOT NULL CHECK (status IN ('completed', 'provisional', 'expired')),
    provisional boolean NOT NULL,
    input_tokens bigint NOT NULL CHECK (input_tokens >= 0),
    output_tokens bigint NOT NULL CHECK (output_tokens >= 0),
    cache_tokens bigint NOT NULL DEFAULT 0 CHECK (cache_tokens >= 0),
    cost_micro bigint NOT NULL CHECK (cost_micro >= 0),
    model_requested text NOT NULL,
    model_actual text NOT NULL,
    route text NOT NULL,
    evidence text NOT NULL,
    settled_at timestamptz NOT NULL DEFAULT now(),
    CHECK (provisional = (status IN ('provisional', 'expired')))
);

CREATE TABLE ledger (
    entry_id bigserial PRIMARY KEY,
    request_id text NOT NULL REFERENCES reservations(request_id),
    account text NOT NULL,
    period text NOT NULL,
    seq integer NOT NULL CHECK (seq >= 1),
    kind text NOT NULL CHECK (kind IN ('charge', 'refund')),
    amount_micro bigint NOT NULL CHECK (amount_micro > 0),
    reason text NOT NULL,
    price_version text NOT NULL CHECK (price_version IN ('p1')),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (request_id, account, seq),
    CHECK ((kind = 'charge' AND reason = 'settle_usage')
        OR (kind = 'refund' AND reason = 'refund_unused'))
);

CREATE TABLE drafts (
    draft_id bigserial PRIMARY KEY,
    trial_id text NOT NULL REFERENCES trials(trial_id),
    body text NOT NULL,
    digest text NOT NULL,
    visibility text NOT NULL DEFAULT 'private' CHECK (visibility = 'private'),
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE answers (
    trial_id text PRIMARY KEY REFERENCES trials(trial_id),
    body text NOT NULL,
    digest text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE audit_events (
    event_id text PRIMARY KEY,
    trial_id text NOT NULL REFERENCES trials(trial_id),
    seq integer NOT NULL CHECK (seq >= 1),
    kind text NOT NULL,
    payload jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (trial_id, seq)
);

CREATE FUNCTION i1_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'append-only table: %', TG_TABLE_NAME;
END
$$;

CREATE TRIGGER usage_append_only BEFORE UPDATE OR DELETE ON usage
    FOR EACH ROW EXECUTE FUNCTION i1_append_only();
CREATE TRIGGER ledger_append_only BEFORE UPDATE OR DELETE ON ledger
    FOR EACH ROW EXECUTE FUNCTION i1_append_only();
CREATE TRIGGER drafts_append_only BEFORE UPDATE OR DELETE ON drafts
    FOR EACH ROW EXECUTE FUNCTION i1_append_only();
CREATE TRIGGER answers_append_only BEFORE UPDATE OR DELETE ON answers
    FOR EACH ROW EXECUTE FUNCTION i1_append_only();
CREATE TRIGGER audit_append_only BEFORE UPDATE OR DELETE ON audit_events
    FOR EACH ROW EXECUTE FUNCTION i1_append_only();

CREATE TABLE turn_events (
    trial_id text NOT NULL REFERENCES trials(trial_id),
    seq integer NOT NULL CHECK (seq >= 1),
    turn_id text NOT NULL,
    kind text NOT NULL,
    payload jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (trial_id, seq)
);
CREATE TRIGGER turn_events_append_only BEFORE UPDATE OR DELETE ON turn_events
    FOR EACH ROW EXECUTE FUNCTION i1_append_only();

CREATE TABLE cancellations (
    trial_id text PRIMARY KEY REFERENCES trials(trial_id),
    requested_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE hub_state (
    key text PRIMARY KEY,
    value bigint NOT NULL
);

INSERT INTO principals VALUES ('owner', 'human'), ('atlas-comparer', 'agent');
INSERT INTO agents VALUES ('atlas-comparer', 'atlas-comparer', 'comparer');
INSERT INTO hub_state VALUES ('epoch', 1);
INSERT INTO budget_counters(account, period, "limit", settled, reserved) VALUES
    ('owner', '2026-12', 1000000000, 0, 0),
    ('recsys', '2026-12', 1000000000, 0, 0);
