-- Which key this person's phones lock their backup with. Only its fingerprint: the key itself never comes here.
alter table users add column lock_id text;
-- The phone talks to Claude itself and says afterwards what that took. Kept with what was set aside, to tell a trial from a plan.
alter table usage_holds add column trial boolean not null default false;

-- The coach texts first from the phone now, so here there's only when to wake it. The old table stays until it's cleared by hand, with the old backups.
create table nudges (
    user_id uuid primary key references users on delete cascade,
    -- The phone's address at Apple, encrypted.
    token bytea not null,
    sandbox boolean not null,
    zone text not null,
    heard_at timestamptz not null,
    next_at timestamptz not null
);
create index on nudges (next_at);
