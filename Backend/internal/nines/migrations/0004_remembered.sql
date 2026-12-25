-- What a deleted account's plan had used this month, so deleting isn't a way to start the month again either.
alter table spent_trials add column month date, add column month_micros bigint not null default 0;
