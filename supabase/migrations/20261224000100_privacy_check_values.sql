-- Slice 02b, part 1: new values for existing types. They can't be used in the same transaction that
-- adds them, so the rest is in the next migration.

-- private: passed the check and kept. blocked: failed it; the photo is deleted, the log entry stays.
alter type public.tray_status add value if not exists 'private';
alter type public.tray_status add value if not exists 'blocked';
alter type public.tray_purge_reason add value if not exists 'unsafe';
