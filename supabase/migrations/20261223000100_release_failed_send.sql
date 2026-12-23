-- Slice 01 follow-up (Codex third review, "failed-send exception to retention").
-- When Auth reports that nothing was sent, forget the hashed address at once. The one-minute send
-- goes, and so does the pending sign-up, unless it still tracks an unverified account from an
-- earlier send that cleanup has to find. A retry reserves both again.
create or replace function public.release_signup_send(p_send_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_hash bytea;
begin
  perform private.lock_accounts();
  delete from private.code_sends where send_id = p_send_id returning email_hash into v_hash;
  delete from private.pending_signups s
  where s.email_hash = v_hash
    and not exists (
      select 1 from auth.users u
      where private.email_hash(u.email) = v_hash and u.email_confirmed_at is null
    );
end;
$$;
