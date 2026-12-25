-- What the coach knows while someone's app is closed, so it can text first. One row for each person who wants that.
create table away (
    user_id uuid primary key references users on delete cascade,
    -- How things stood when the app last sent it, encrypted with their own key.
    letter bytea not null,
    -- What was texted lately and what the app hasn't taken in yet, encrypted the same way.
    book bytea,
    heard_at timestamptz not null,
    used_at timestamptz not null,
    -- When to look in again. Nothing means not until the app is opened.
    next_at timestamptz,
    looks_day date,
    looks_micros bigint not null default 0,
    failures integer not null default 0
);
create index on away (next_at) where next_at is not null;
