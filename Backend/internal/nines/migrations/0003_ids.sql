-- How Anthropic knows someone. Kept here so the admin page can find people without having the server's keys.
alter table users add column anthropic_id text;
create index on users (anthropic_id);
