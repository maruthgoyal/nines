-- Whose sign-in this is, under a keyed hash, so changing user_id in the database doesn't let anyone in as someone else.
alter table sessions add column owner bytea;
