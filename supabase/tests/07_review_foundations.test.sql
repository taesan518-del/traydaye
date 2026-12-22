-- Local synthetic accounts only. No committed fixtures.
begin;
select plan(10);
create temp table review_ctx as
select gen_random_uuid() as member_id, gen_random_uuid() as pending_id,
       private.issue_invite('Member', now() + interval '1 day') as first_code,
       private.issue_invite('Pending', now() + interval '1 day') as spare,
       gen_random_uuid()::text as client;
insert into auth.users (id, email, email_confirmed_at, created_at, aud, role)
select id, id || '@review.example.test', now(), now(), 'authenticated', 'authenticated'
from (select member_id as id from review_ctx union all select pending_id from review_ctx) ids;

select is(public.redeem_invite(member_id, first_code, '1.0.0', 'ios')->>'status',
          'redeemed', 'fixture joins') from review_ctx;
select is(public.redeem_invite(pending_id, lower(left(first_code,5) || '-' || right(first_code,5)),
          '1.0.0', 'ios')->>'status', 'invalid_invite', 'normalized replay refused') from review_ctx;

-- A used invite is exempt while its owner exists.
insert into private.invite_failures(client_key)
select client from review_ctx cross join generate_series(1,29);
select is(public.check_invite(client, first_code), '{"status":"invalid_invite"}'::jsonb,
          'used code returns no name') from review_ctx;
select is(public.check_invite(client, spare)->>'status', 'valid',
          'used code did not consume the last guess') from review_ctx;

select public.begin_account_deletion(member_id) from review_ctx;
select ok(not (public.redeem_invite(member_id, first_code, '1.0.0', 'ios') ? 'display_name'),
          'a frozen profile stays private on a completion retry') from review_ctx;
delete from auth.users where id = (select member_id from review_ctx);
select is(public.check_invite(client, first_code), '{"status":"invalid_invite"}'::jsonb,
          'deleted invite stays invalid') from review_ctx;
select is(public.check_invite(client, spare)->>'status', 'valid',
          'a previously used code remains exempt after account deletion') from review_ctx;

-- Model a stalled Auth removal after the freeze, before onboarding completes.
select public.begin_account_deletion(pending_id) from review_ctx;
select isnt(public.redeem_invite(pending_id, spare, '1.0.0', 'ios')->>'status',
            'redeemed', 'pending deletion prevents joining') from review_ctx;
select ok(used_by is null, 'pending deletion preserves the unused invite')
from public.cohort_invites join review_ctx on code = spare;
select is((select count(*) from public.analytics_delivery join review_ctx on actor_id = pending_id),
          0::bigint, 'no new analytics after deletion starts');
select * from finish();
rollback;
