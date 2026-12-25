-- Usernames that could pass for San or TrayDaye are kept back, and San can claim one.
begin;
select plan(63);
delete from auth.users;
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'one@names.example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'two@names.example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000c3', 'invited@names.example.test', now(), 'authenticated', 'authenticated');
\set a '00000000-0000-0000-0000-0000000000a1'
\set b '00000000-0000-0000-0000-0000000000b2'
\set c '00000000-0000-0000-0000-0000000000c3'
create function pg_temp.join(p_user uuid, p_username text) returns text language sql as
  $$ select public.join_traydaye(p_user, 'Mina', 'Lee', p_username, '1.0.0', 'ios') ->> 'status' $$;

select is(pg_temp.join(:'a', x), 'username_taken', x || ' is kept back') from unnest(array[
  'admin', 'ADMIN', 'admin_', 'adm1n', 'administrator', 'support', 'supp0rt', 'support_team', 'traydaye', 'tray_daye', 'tr4yd4ye',
  'my_traydaye', 'traydaye_help', 'san', 'San', ' san ', '_san_', 's_a_n', '5an', 's4n', 'san1', 'san_2027', 'official_san',
  'san_official', 'san_admin', 'team', 'staff', 'help', 'he1p', 'helpdesk', 'moderator', 'security', 'privacy', 'owner', 'system',
  '1san', '007san7', 'the_san', 'real_san', 'rea1_5an']) x;
select is((select count(*)::int from public.profiles) + (select count(*)::int from public.analytics_delivery), 0, 'and none of them created anything');
select ok(not private.is_reserved_username(x), x || ' is free') from unnest(array[
  'sandra', 'sandy', 'santiago', 'san_lee', 'susan', 'hassan', 'sam', 'badminton', 'helpful_hana', 'tray_day', 'mina_lee9', 'samson1', 'theresa', 'realtor']) x;

insert into public.profiles (id, first_name) values (:'c', 'Ivy');
select is(pg_temp.join(:'c', 'san'), 'username_taken', 'someone finishing a profile made with an invite cannot take one either');
select is(pg_temp.join(:'a', 'san_lee'), 'joined', 'San joins with another username');
select pg_temp.join(:'b', 'mina');

set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}';
select throws_ok($$select private.claim_username('mina', 'san')$$, '42501', null, 'a member cannot claim a username');
reset role;
set local role service_role;
select throws_ok($$select private.claim_username('mina', 'san')$$, '42501', null, 'nor can the server functions');
reset role;
select is(private.claim_username(' San_Lee ', ' SAN '), '@san_lee is now @san.', 'San claims san in the dashboard');
select is((select username from public.profiles where id = :'a'), 'san', 'and has it');
select throws_ok($$select private.claim_username('mina', 'san')$$, 'P0001', 'somebody already has the username san', 'nobody else can be given it');
select throws_ok($$select private.claim_username('nobody', 'admin')$$, 'P0001', 'no member has the username nobody', 'a mistyped username is refused');
select * from finish();
rollback;
