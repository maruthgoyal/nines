create table users (
    id uuid primary key default gen_random_uuid(),
    apple_sub text unique,
    email text,
    -- Kept so Apple can be told to forget the sign-in when the account is deleted. Encrypted.
    apple_refresh_token bytea,
    -- This person's own encryption key, itself encrypted with the server's.
    data_key bytea not null,
    -- Goes up with every synced change.
    rev bigint not null default 0,
    consent_version int not null default 0,
    consent_at timestamptz,
    trial_micros bigint not null default 0,
    stripe_customer_id text unique,
    created_at timestamptz not null default now(),
    last_seen_at timestamptz not null default now()
);

create table sessions (
    token_hash bytea primary key,
    user_id uuid not null references users on delete cascade,
    device text not null default '',
    created_at timestamptz not null default now(),
    last_used_at timestamptz not null default now(),
    expires_at timestamptz not null
);
create index on sessions (user_id);
create index on sessions (expires_at);

create table used_nonces (
    nonce_hash bytea primary key,
    expires_at timestamptz not null
);

create table subscriptions (
    provider text not null check (provider in ('apple', 'stripe')),
    external_id text not null,
    user_id uuid not null references users on delete cascade,
    product text not null,
    status text not null,
    -- The plan works until this moment, whatever the status says.
    valid_until timestamptz not null,
    auto_renew boolean not null,
    sandbox boolean not null default false,
    -- When the provider said this. Older news never overwrites newer.
    as_of timestamptz not null,
    primary key (provider, external_id)
);
create index on subscriptions (user_id);
create index on subscriptions (valid_until);

create table usage_months (
    user_id uuid not null references users on delete cascade,
    month date not null,
    cost_micros bigint not null default 0,
    requests bigint not null default 0,
    input_tokens bigint not null default 0,
    cache_read_tokens bigint not null default 0,
    cache_write_tokens bigint not null default 0,
    output_tokens bigint not null default 0,
    searches bigint not null default 0,
    primary key (user_id, month)
);

-- Money set aside for replies still being written, so many at once can't overspend.
create table usage_holds (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references users on delete cascade,
    micros bigint not null,
    expires_at timestamptz not null
);
create index on usage_holds (user_id);

-- What deleted accounts used of their free trial, under a keyed hash, so deleting isn't a way to start again.
create table spent_trials (
    sub_hash bytea primary key,
    micros bigint not null,
    expires_at timestamptz not null
);

create table records (
    user_id uuid not null references users on delete cascade,
    kind text not null,
    key text not null,
    ord double precision not null default 0,
    -- Encrypted with the person's data key. Null once deleted.
    body bytea,
    rev bigint not null,
    updated_at timestamptz not null default now(),
    primary key (user_id, kind, key)
);
create index on records (user_id, rev);

create table jobs (
    id bigserial primary key,
    kind text not null,
    payload bytea not null,
    attempts int not null default 0,
    run_at timestamptz not null default now(),
    last_error text,
    created_at timestamptz not null default now()
);
create index on jobs (run_at);

create table crash_reports (
    id bigserial primary key,
    app_version text not null,
    os_version text not null,
    report jsonb not null,
    created_at timestamptz not null default now()
);
create index on crash_reports (created_at);
