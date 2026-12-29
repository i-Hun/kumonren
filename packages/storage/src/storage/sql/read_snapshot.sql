-- Set before the first read, never on the pool session itself.
set transaction isolation level repeatable read, read only;
