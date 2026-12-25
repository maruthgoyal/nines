-- Until then this person has a full plan for nothing, given to them on the admin page.
alter table users add column free_until timestamptz;
