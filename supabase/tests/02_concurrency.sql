-- Run only against a disposable local database. app.test_dblink_conninfo
-- must connect to the same local cluster as a role that can SET ROLE below.
begin;
create schema if not exists extensions;
create extension if not exists dblink with schema extensions;
create schema phase2_race;
set local search_path = extensions, public;

create function phase2_race.id(n integer)
returns uuid language sql immutable as $$
  select ('ad010000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;

create function phase2_race.wait_for_writer(waiting_pid integer, holding_pid integer)
returns void language plpgsql as $$
declare deadline timestamptz := clock_timestamp() + interval '5 seconds';
begin
  loop
    if holding_pid = any(pg_blocking_pids(waiting_pid)) then
      return;
    end if;
    if clock_timestamp() >= deadline then
      raise exception 'Second writer did not wait for the first';
    end if;
    perform pg_sleep(0.02);
  end loop;
end;
$$;

create function phase2_race.expect_remote_failure(connection text, expected_message text)
returns void language plpgsql as $$
begin
  perform from dblink_get_result(connection, false) as result(value text);
  if strpos(dblink_error_message(connection), expected_message) = 0 then
    raise exception 'Expected remote failure %, got %', expected_message, dblink_error_message(connection);
  end if;
  -- dblink requires draining the final empty result of an async query.
  perform from dblink_get_result(connection, false) as result(value text);
end;
$$;

insert into auth.users (id, email, email_confirmed_at)
select phase2_race.id(n), n || '@concurrency.test', now() from unnest(array[11,12,13]) n;
insert into public.universities (id, slug, time_zone, max_bio_length, max_profile_photos, max_profile_interests)
values (phase2_race.id(1), 'race-campus', 'UTC', 200, 2, 4);
insert into public.university_email_domains values (phase2_race.id(1), 'concurrency.test');
select public.set_student_membership(phase2_race.id(1), phase2_race.id(n), 'active') from unnest(array[11,12,13]) n;
insert into public.matching_cycles
  (university_id, id, mode, week_of, opens_at, closes_at, reveals_at, accept_until, access_until, max_matches_per_student)
select phase2_race.id(1), phase2_race.id(n), 'date', current_date - n * 7,
  now() - interval '2 hours', now() - interval '90 minutes', now() - interval '1 hour',
  now() + interval '1 hour', now() + interval '2 hours', 1
from unnest(array[101,102,103,104]) n;
insert into public.cycle_opt_ins
select phase2_race.id(1), phase2_race.id(cycle), phase2_race.id(student), true
from unnest(array[101,102,103,104]) cycle cross join unnest(array[11,12,13]) student;
commit;

set search_path = extensions, public;

do $$
declare
  conninfo text := current_setting('app.test_dblink_conninfo') || ' dbname=' || current_database();
  tenant uuid := phase2_race.id(1);
  first_pid integer;
  second_pid integer;
  first_published timestamptz;
  second_published timestamptz;
  first_match uuid;
  pairs_12 jsonb := jsonb_build_array(jsonb_build_object('student_a', phase2_race.id(11), 'student_b', phase2_race.id(12)));
  pairs_13 jsonb := jsonb_build_array(jsonb_build_object('student_a', phase2_race.id(11), 'student_b', phase2_race.id(13)));
begin
  perform dblink_connect('writer_a', conninfo);
  perform dblink_connect('writer_b', conninfo);
  select pid into first_pid from dblink('writer_a', 'select pg_backend_pid()') as peer(pid integer);
  select pid into second_pid from dblink('writer_b', 'select pg_backend_pid()') as peer(pid integer);
  perform dblink_exec('writer_a', 'set statement_timeout = ''15s''');
  perform dblink_exec('writer_b', 'set statement_timeout = ''15s''');
  perform dblink_exec('writer_a', 'set role service_role');
  perform dblink_exec('writer_b', 'set role service_role');

  -- Two publishers. The second waits and receives the first publication timestamp.
  perform dblink_exec('writer_a', 'begin');
  select published into first_published from dblink('writer_a',
    format('select public.publish_matches(%L,%L,%L)', tenant, phase2_race.id(101), pairs_12)
  ) as result(published timestamptz);
  perform dblink_send_query('writer_b',
    format('select public.publish_matches(%L,%L,%L)', tenant, phase2_race.id(101), pairs_12));
  perform phase2_race.wait_for_writer(second_pid, first_pid);
  perform dblink_exec('writer_a', 'commit');
  select published into second_published from dblink_get_result('writer_b') as result(published timestamptz);
  perform from dblink_get_result('writer_b') as result(published timestamptz);
  if first_published is distinct from second_published or
    (select count(*) from public.matches where university_id = tenant and cycle_id = phase2_race.id(101)) <> 1 then
    raise exception 'Concurrent publication duplicated the result';
  end if;

  -- Both responses target the same match without overwriting the other student's decision.
  select id into first_match from public.matches where university_id = tenant and cycle_id = phase2_race.id(101);
  perform dblink_exec('writer_a', 'set role authenticated');
  perform dblink_exec('writer_b', 'set role authenticated');
  perform dblink_exec('writer_a', format('set request.jwt.claim.sub = %L', phase2_race.id(11)));
  perform dblink_exec('writer_b', format('set request.jwt.claim.sub = %L', phase2_race.id(12)));
  perform dblink_exec('writer_a', 'begin');
  perform from dblink('writer_a', format('select 1 from public.respond_to_match(%L,%L,%L,''accepted'')',
    tenant, phase2_race.id(101), first_match)) as result(value integer);
  perform dblink_send_query('writer_b', format('select 1 from public.respond_to_match(%L,%L,%L,''accepted'')',
    tenant, phase2_race.id(101), first_match));
  perform phase2_race.wait_for_writer(second_pid, first_pid);
  perform dblink_exec('writer_a', 'commit');
  perform from dblink_get_result('writer_b') as result(value integer);
  perform from dblink_get_result('writer_b') as result(value integer);
  if (select count(*) from public.match_members where university_id = tenant
    and cycle_id = phase2_race.id(101) and match_id = first_match and decision = 'accepted') <> 2 then
    raise exception 'Concurrent acceptance lost a response';
  end if;

  -- A block based on the revealed result commits before the next publisher.
  perform dblink_exec('writer_b', 'set role service_role');
  perform dblink_exec('writer_a', 'begin');
  perform from dblink('writer_a', format('select 1 from public.set_student_block(%L,%L,true)', tenant, phase2_race.id(12)))
    as result(value integer);
  perform dblink_send_query('writer_b',
    format('select public.publish_matches(%L,%L,%L)', tenant, phase2_race.id(102), pairs_12));
  perform phase2_race.wait_for_writer(second_pid, first_pid);
  perform dblink_exec('writer_a', 'commit');
  perform phase2_race.expect_remote_failure('writer_b', 'Pair is no longer eligible');

  -- Make cycle 103 cross the cutoff after the opt-out has acquired its lock.
  perform dblink_exec('writer_a', 'reset role');
  perform dblink_exec('writer_a', format(
    'update public.matching_cycles set closes_at = clock_timestamp() + interval ''4 seconds'',
      reveals_at = clock_timestamp() + interval ''5 seconds'' where university_id = %L and id = %L',
    tenant, phase2_race.id(103)));
  perform dblink_exec('writer_a', 'set role authenticated');
  perform dblink_exec('writer_a', 'begin');
  perform from dblink('writer_a', format('select 1 from public.set_cycle_opt_in(%L,%L,false)', tenant, phase2_race.id(103)))
    as result(value integer);
  perform dblink_send_query('writer_b',
    format('select public.publish_matches(%L,%L,%L)', tenant, phase2_race.id(103), pairs_13));
  perform phase2_race.wait_for_writer(second_pid, first_pid);
  perform pg_sleep(greatest(0, extract(epoch from (
    select closes_at - clock_timestamp() from public.matching_cycles
    where university_id = tenant and id = phase2_race.id(103)
  ))));
  perform dblink_exec('writer_a', 'commit');
  perform phase2_race.expect_remote_failure('writer_b', 'Pair is no longer eligible');

  -- A concurrent revocation clears eligibility and invalidates existing matches.
  perform dblink_exec('writer_a', 'set role service_role');
  perform dblink_exec('writer_a', 'begin');
  perform from dblink('writer_a',
    format('select 1 from public.set_student_membership(%L,%L,''revoked'')', tenant, phase2_race.id(13)))
    as result(value integer);
  perform dblink_send_query('writer_b',
    format('select public.publish_matches(%L,%L,%L)', tenant, phase2_race.id(104), pairs_13));
  perform phase2_race.wait_for_writer(second_pid, first_pid);
  perform dblink_exec('writer_a', 'commit');
  perform phase2_race.expect_remote_failure('writer_b', 'Pair is no longer eligible');

  if exists (select from public.matching_cycles where university_id = tenant
    and id in (phase2_race.id(102), phase2_race.id(103), phase2_race.id(104)) and published_at is not null) then
    raise exception 'Ineligible publication left a marker';
  end if;
  if not exists (select from public.matches where university_id = tenant
    and cycle_id = phase2_race.id(101) and invalidated_at is not null) then
    raise exception 'Block did not invalidate the already published match';
  end if;

  perform dblink_disconnect('writer_a');
  perform dblink_disconnect('writer_b');
exception when others then
  if 'writer_a' = any(dblink_get_connections()) then perform dblink_disconnect('writer_a'); end if;
  if 'writer_b' = any(dblink_get_connections()) then perform dblink_disconnect('writer_b'); end if;
  raise;
end;
$$;

begin;
select public.prepare_account_deletion(phase2_race.id(n), 'erase') from unnest(array[11,12,13]) n;
delete from auth.users where id in (phase2_race.id(11), phase2_race.id(12), phase2_race.id(13));
delete from public.matching_cycles where university_id = phase2_race.id(1);
delete from public.university_email_domains where university_id = phase2_race.id(1);
delete from public.universities where id = phase2_race.id(1);
drop schema phase2_race cascade;
commit;
reset search_path;
