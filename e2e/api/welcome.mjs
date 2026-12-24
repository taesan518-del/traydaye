// Makes a made-up San (@san_test) on the LOCAL stack and sets that account as the welcome offer,
// for e2e/welcome_offer.yaml. Does nothing if a welcome account is already set.
// Run from the repo root after `supabase start`: node e2e/api/welcome.mjs
import { execFileSync } from 'node:child_process';

const sql = `do $$
declare v_id uuid := gen_random_uuid();
begin
  if exists (select 1 from private.welcome_friend) then return; end if;
  insert into auth.users (instance_id, id, email, email_confirmed_at, aud, role, confirmation_token, recovery_token, email_change_token_new, email_change, created_at, updated_at)
  values ('00000000-0000-0000-0000-000000000000', v_id, 'san-test@welcome.example.test', now(), 'authenticated', 'authenticated', '', '', '', '', now(), now());
  insert into public.profiles (id, first_name, last_name, username) values (v_id, 'San', 'Test', 'san_test');
  perform private.set_welcome_friend('san_test');
end $$;
select 'New members are offered @' || username from public.profiles join private.welcome_friend on user_id = id;`;
console.log(execFileSync('docker', ['exec', 'supabase_db_traydaye', 'psql', '-U', 'postgres', '-qAtc', sql], { encoding: 'utf8' }).trim());
