-- What Claude may cost this person in a month, in millionths of a dollar, when it isn't the usual. Set on the admin page.
alter table users add column monthly_micros bigint check (monthly_micros > 0);
