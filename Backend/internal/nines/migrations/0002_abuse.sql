alter table users
    -- A keyed hash of the network the account was made from, to spot one person making many. Gone after 30 days.
    add column network bytea,
    add column banned_at timestamptz,
    add column ban_reason text,
    -- When a person last looked at this account and found it fine. What happened before then no longer counts.
    add column reviewed_at timestamptz,
    -- When the chores last asked someone to look at it, so they ask once.
    add column flagged_at timestamptz;
create index on users (network) where network is not null;
create index on users (lower(email));
create index on users (created_at);

-- So deleting a closed account isn't a way back in either.
alter table spent_trials add column banned_at timestamptz;

-- How often something odd happened, per person and day. Never what was said.
create table signals (
    user_id uuid not null references users on delete cascade,
    kind text not null,
    day date not null,
    n int not null default 1,
    primary key (user_id, kind, day)
);
create index on signals (day);

create table usage_days (
    user_id uuid not null references users on delete cascade,
    day date not null,
    cost_micros bigint not null default 0,
    requests bigint not null default 0,
    primary key (user_id, day)
);
create index on usage_days (day);

-- What all free trials cost together. Kept apart from people, so deleting accounts doesn't lower it.
create table trial_days (
    day date primary key,
    micros bigint not null
);

-- Who did what on the admin page.
create table admin_log (
    id bigserial primary key,
    at timestamptz not null default now(),
    who text not null,
    action text not null,
    user_id uuid,
    note text not null default ''
);
create index on admin_log (user_id);
