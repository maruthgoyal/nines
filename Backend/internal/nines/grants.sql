-- Who may do what. Runs after every update of the database, so a new table is covered at once.
-- Each service signs in as one of two logins, and `nines rotate` moves it from one to the other, so a new password never locks it out.
do $$
declare r text;
begin
    foreach r in array array['nines_server', 'nines_admin'] loop
        begin
            execute format('create role %I nologin', r);
            execute format('create role %I login in role %I', r || '_a', r);
            execute format('create role %I login in role %I', r || '_b', r);
        exception when duplicate_object or unique_violation then null;
        end;
    end loop;
end $$;

grant usage on schema public to nines_server, nines_admin;

-- The server: everything in the tables, nothing about the tables themselves.
grant select, insert, update, delete on all tables in schema public to nines_server;
grant usage on all sequences in schema public to nines_server;
revoke all on migrations from nines_server;

-- The admin page: what it shows and what its buttons do. No backups, keys, Apple IDs or sign-in tokens.
revoke all on all tables in schema public from nines_admin;
grant select (id, email, rev, consent_version, trial_micros, created_at, last_seen_at, network, banned_at, ban_reason, reviewed_at, anthropic_id, free_until, monthly_micros, lock_id),
    update (banned_at, ban_reason, reviewed_at, free_until, monthly_micros) on users to nines_admin;
grant select on subscriptions, usage_months, usage_days, trial_days, signals to nines_admin;
grant select (created_at) on crash_reports to nines_admin;
grant select (user_id, device, created_at, last_used_at, expires_at), delete on sessions to nines_admin;
grant select (user_id), delete on nudges to nines_admin;
grant select, insert on admin_log to nines_admin;
grant usage on sequence admin_log_id_seq to nines_admin;
