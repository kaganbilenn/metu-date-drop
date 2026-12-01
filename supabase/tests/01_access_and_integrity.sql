begin;

create schema phase2_test;
grant usage on schema phase2_test to anon, authenticated, service_role;

create function phase2_test.id(n integer)
returns uuid language sql immutable as $$
  select ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;

create function phase2_test.viewer(n integer)
returns text language sql as $$
  select set_config('request.jwt.claim.sub', phase2_test.id(n)::text, true);
$$;

create function phase2_test.check_that(ok boolean, label text)
returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'Failed: %', label; end if;
end;
$$;

create function phase2_test.expect_state(statement text, wanted text)
returns void language plpgsql as $$
begin
  execute statement;
  raise exception 'Expected SQLSTATE %', wanted;
exception when others then
  if sqlstate <> wanted then raise; end if;
end;
$$;

create function phase2_test.pair_list(a integer, b integer)
returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('student_a', phase2_test.id(a), 'student_b', phase2_test.id(b)));
$$;

insert into auth.users (id, email, email_confirmed_at) values
  (phase2_test.id(11), 'one@campus.test', now()),
  (phase2_test.id(12), 'two@campus.test', now()),
  (phase2_test.id(13), 'three@campus.test', now()),
  (phase2_test.id(21), 'one@other.test', now()),
  (phase2_test.id(22), 'two@other.test', now()),
  (phase2_test.id(23), 'pending@campus.test', null);

set local role service_role;
insert into public.universities (id, slug, time_zone, max_bio_length, max_profile_photos, max_profile_interests)
values (phase2_test.id(1), 'test-campus', 'UTC', 280, 2, 4), (phase2_test.id(2), 'test-other', 'UTC', 280, 2, 4);
insert into public.university_email_domains values
  (phase2_test.id(1), 'campus.test'), (phase2_test.id(2), 'other.test');
insert into public.university_contact_channels values (phase2_test.id(1), 'test_channel');
insert into public.university_report_reasons values (phase2_test.id(1), 'test_reason');

select phase2_test.expect_state(
  $test$select public.set_student_membership(phase2_test.id(1), phase2_test.id(23), 'active')$test$, '42501');
select phase2_test.expect_state(
  $test$select public.set_student_membership(phase2_test.id(2), phase2_test.id(11), 'active')$test$, '42501');

select public.set_student_membership(phase2_test.id(1), phase2_test.id(n), 'active') from unnest(array[11,12,13]) n;
select public.set_student_membership(phase2_test.id(2), phase2_test.id(21), 'active');
select public.set_university_moderator(phase2_test.id(1), phase2_test.id(22), true);
insert into public.matching_cycles
  (university_id, id, mode, week_of, opens_at, closes_at, reveals_at, accept_until, access_until,
    max_matches_per_student, is_test, participation_requirements)
select phase2_test.id(1), phase2_test.id(n), mode::public.drop_mode, current_date - n * 7,
  now() - interval '2 hours', now() + closing, now() + reveal,
  now() + interval '1 hour', now() + interval '2 hours', 1, true, '{}'::text[]
from (values
  (101, 'date', interval '-90 minutes', interval '-1 hour'),
  (102, 'friend', interval '-90 minutes', interval '-1 hour'),
  (103, 'date', interval '-90 minutes', interval '20 minutes'),
  (104, 'friend', interval '5 minutes', interval '10 minutes'),
  (105, 'date', interval '-90 minutes', interval '-1 hour'),
  (106, 'date', interval '-90 minutes', interval '-1 hour')
) fixture(n, mode, closing, reveal);

reset role;
insert into public.cycle_opt_ins
select phase2_test.id(1), phase2_test.id(cycle), phase2_test.id(student), true
from unnest(array[101,102,103,105,106]) cycle cross join unnest(array[11,12,13]) student;

select phase2_test.expect_state(
  $test$insert into public.cycle_opt_ins values (phase2_test.id(1), phase2_test.id(101), phase2_test.id(21), true)$test$,
  '23503');

do $$
begin
  begin
    insert into public.matches (university_id, cycle_id, id, student_a, student_b)
    values (phase2_test.id(1), phase2_test.id(106), phase2_test.id(999), phase2_test.id(11), phase2_test.id(12));
    set constraints all immediate;
    raise exception 'Expected an invalid match to fail';
  exception when check_violation then
    null;
  end;
end;
$$;

set local role anon;
select phase2_test.expect_state($test$select * from public.get_my_matches(phase2_test.id(1))$test$, '42501');
select phase2_test.expect_state($test$select * from public.profiles$test$, '42501');

set local role authenticated;
select phase2_test.viewer(11);
select public.save_profile(phase2_test.id(1), 'First student', null, null, true, '{}');
select public.set_my_contact(phase2_test.id(1), 'test_channel', 'first contact');
select public.set_cycle_opt_in(phase2_test.id(1), phase2_test.id(104), true);
select public.set_cycle_opt_in(phase2_test.id(1), phase2_test.id(104), false);
select phase2_test.check_that(
  (select not is_active from public.cycle_opt_ins where cycle_id = phase2_test.id(104)), 'opt-in withdrawal');
select phase2_test.expect_state(
  $test$select public.set_cycle_opt_in(phase2_test.id(1), phase2_test.id(101), true)$test$, '55000');
select phase2_test.expect_state(
  $test$select public.set_cycle_opt_in(phase2_test.id(2), phase2_test.id(104), true)$test$, '42501');
select phase2_test.expect_state(
  $test$select public.publish_matches(phase2_test.id(1), phase2_test.id(101), '[]')$test$, '42501');
select phase2_test.expect_state(
  $test$select public.prepare_account_deletion(phase2_test.id(11), 'erase')$test$, '42501');
select phase2_test.expect_state($test$select * from private.contact_details$test$, '42501');
select phase2_test.expect_state($test$select * from public.match_members$test$, '42501');
select phase2_test.expect_state($test$select publication_digest from public.matching_cycles$test$, '42501');

select phase2_test.viewer(12);
select public.save_profile(phase2_test.id(1), 'Second student', null, null, true, '{}');
select public.set_my_contact(phase2_test.id(1), 'test_channel', 'second contact');
select phase2_test.check_that((select count(*) = 1 from public.profiles), 'no pre-reveal profile discovery');

reset role;
insert into storage.objects (bucket_id, name) values ('profile-photos', phase2_test.id(900)::text);
set local role service_role;
select public.register_profile_photo(phase2_test.id(1), phase2_test.id(12), phase2_test.id(900), 0);
select public.register_profile_photo(phase2_test.id(1), phase2_test.id(12), phase2_test.id(900), 0);

select phase2_test.expect_state(
  $test$select public.publish_matches(phase2_test.id(1), phase2_test.id(106), phase2_test.pair_list(11,21))$test$,
  '23514');
select phase2_test.expect_state(
  $test$select public.publish_matches(phase2_test.id(1), phase2_test.id(106),
    phase2_test.pair_list(11,12) || phase2_test.pair_list(12,11))$test$, '23505');
select phase2_test.check_that(
  (select published_at is null from public.matching_cycles where id = phase2_test.id(106)),
  'invalid publication rolls back');
select phase2_test.expect_state(
  $test$select public.publish_matches(phase2_test.id(1), phase2_test.id(106),
    phase2_test.pair_list(11,12) || phase2_test.pair_list(11,13))$test$, '23514');
select public.publish_matches(phase2_test.id(1), phase2_test.id(101), phase2_test.pair_list(11,12));
select phase2_test.check_that(
  (select published_at from public.matching_cycles where id = phase2_test.id(101))
    = public.publish_matches(phase2_test.id(1), phase2_test.id(101), phase2_test.pair_list(12,11)),
  'canonical replay preserves publication');
select phase2_test.expect_state(
  $test$select public.publish_matches(phase2_test.id(1), phase2_test.id(101), phase2_test.pair_list(11,13))$test$,
  '23505');
select public.publish_matches(phase2_test.id(1), phase2_test.id(102), phase2_test.pair_list(11,12));
select public.publish_matches(phase2_test.id(1), phase2_test.id(103), phase2_test.pair_list(11,13));
select public.publish_matches(phase2_test.id(1), phase2_test.id(105), phase2_test.pair_list(11,13));

reset role;
set constraints all immediate;
set constraints all deferred;
create function phase2_test.match_key(cycle integer)
returns uuid language sql security definer set search_path = '' as $$
  select id from public.matches m where m.cycle_id = phase2_test.id(cycle) and m.university_id = phase2_test.id(1);
$$;

set local role authenticated;
select phase2_test.viewer(21);
select phase2_test.check_that((select count(*) = 0 from public.profiles), 'tenant profile isolation');
select phase2_test.check_that((select count(*) = 0 from public.get_my_matches(phase2_test.id(1))), 'tenant match isolation');
select phase2_test.check_that(not public.authorize_profile_photo(phase2_test.id(1), phase2_test.id(900)), 'tenant photo isolation');
select phase2_test.expect_state(
  $test$select public.respond_to_match(phase2_test.id(1), phase2_test.id(101), phase2_test.match_key(101), 'accepted')$test$,
  '42501');

select phase2_test.viewer(11);
select phase2_test.check_that((select count(*) = 3 from public.get_my_matches(phase2_test.id(1))), 'unrevealed match hidden');
select phase2_test.check_that((select count(*) = 2 from public.profiles), 'eligible counterpart profile visible');
select phase2_test.check_that(public.authorize_profile_photo(phase2_test.id(1), phase2_test.id(900)), 'authorized proxy check');
select phase2_test.check_that((select count(*) = 0 from storage.objects), 'direct Storage denied despite permissive policy');
select public.respond_to_match(phase2_test.id(1), phase2_test.id(101), phase2_test.match_key(101), 'accepted');
select phase2_test.check_that(
  (select count(*) = 0 from public.get_match_contact(phase2_test.id(1), phase2_test.id(101), phase2_test.match_key(101))),
  'single acceptance cannot disclose contact');

select phase2_test.viewer(12);
select public.respond_to_match(phase2_test.id(1), phase2_test.id(101), phase2_test.match_key(101), 'accepted');
select public.respond_to_match(phase2_test.id(1), phase2_test.id(101), phase2_test.match_key(101), 'accepted');
select public.respond_to_match(phase2_test.id(1), phase2_test.id(102), phase2_test.match_key(102), 'declined');
select public.respond_to_match(phase2_test.id(1), phase2_test.id(102), phase2_test.match_key(102), 'declined');

select phase2_test.viewer(11);
select phase2_test.check_that((select count(*) = 1 from public.get_match_contact(
  phase2_test.id(1), phase2_test.id(101), phase2_test.match_key(101)) where contact_value = 'second contact'), 'mutual acceptance');
select phase2_test.check_that((select count(*) = 0 from public.get_my_matches(phase2_test.id(1))
  where cycle_id = phase2_test.id(102)), 'decline revokes access');

reset role;
update public.matching_cycles set accept_until = now() - interval '10 minutes' where id = phase2_test.id(101);
update public.matching_cycles set accept_until = now() - interval '10 minutes' where id = phase2_test.id(105);
set local role authenticated;
select phase2_test.check_that((select count(*) = 1 from public.get_match_contact(
  phase2_test.id(1), phase2_test.id(101), phase2_test.match_key(101))), 'mutual contact survives response deadline');
select phase2_test.check_that((select count(*) = 0 from public.get_my_matches(phase2_test.id(1))
  where cycle_id = phase2_test.id(105)), 'pending match expires at response deadline');
select phase2_test.expect_state(
  $test$select public.respond_to_match(phase2_test.id(1), phase2_test.id(105), phase2_test.match_key(105), 'accepted')$test$,
  '42501');

select public.set_student_block(phase2_test.id(1), phase2_test.id(12), true);
select phase2_test.check_that(not public.authorize_profile_photo(phase2_test.id(1), phase2_test.id(900)), 'block revokes photo');
select phase2_test.check_that((select count(*) = 0 from public.get_match_contact(
  phase2_test.id(1), phase2_test.id(101), phase2_test.match_key(101))), 'block revokes contact');
select public.file_match_report(phase2_test.id(1), phase2_test.id(101), phase2_test.match_key(101), 'test_reason');
select phase2_test.check_that((select count(*) = 1 from public.get_my_reports(phase2_test.id(1))), 'reporter sees case status');
select phase2_test.check_that((select count(*) = 0 from public.reports), 'reporter has no case internals');
select public.set_student_block(phase2_test.id(1), phase2_test.id(12), false);
select phase2_test.check_that(not public.authorize_profile_photo(phase2_test.id(1), phase2_test.id(900)), 'unblock does not restore result');

select phase2_test.viewer(22);
select phase2_test.check_that((select count(*) = 1 from public.reports), 'campus moderator scope');
select public.set_report_closed(phase2_test.id(1), (select id from public.reports), true);
select public.set_report_closed(phase2_test.id(1), (select id from public.reports), true);
select phase2_test.check_that((select count(*) = 1 from public.moderation_actions), 'moderation retry adds no duplicate action');

reset role;
update public.matching_cycles set reveals_at = now() - interval '1 hour' where id = phase2_test.id(103);
set local role authenticated;
select phase2_test.viewer(11);
select phase2_test.check_that((select count(*) = 1 from public.get_my_matches(phase2_test.id(1))), 'newly revealed match visible');
set local role service_role;
select public.set_student_membership(phase2_test.id(1), phase2_test.id(13), 'suspended');
set local role authenticated;
select phase2_test.check_that((select count(*) = 0 from public.get_my_matches(phase2_test.id(1))), 'suspension revokes access');

reset role;
update public.matching_cycles set max_matches_per_student = 2 where id = phase2_test.id(106);
select public.set_student_membership(phase2_test.id(1), phase2_test.id(13), 'active');
update public.cycle_opt_ins set is_active = true where cycle_id = phase2_test.id(106) and user_id = phase2_test.id(13);
set local role service_role;
select public.publish_matches(phase2_test.id(1), phase2_test.id(106),
  phase2_test.pair_list(11,12) || phase2_test.pair_list(11,13));
reset role;
set constraints all immediate;
set constraints all deferred;
create function phase2_test.match_with(cycle integer, peer integer)
returns uuid language sql security definer set search_path = '' as $$
  select id from public.matches where university_id = phase2_test.id(1)
    and cycle_id = phase2_test.id(cycle) and student_a = phase2_test.id(11) and student_b = phase2_test.id(peer);
$$;

set local role authenticated;
select phase2_test.check_that((select count(*) = 2 from public.get_my_matches(phase2_test.id(1))
  where cycle_id = phase2_test.id(106)), 'a cycle can allow more than one result');
select public.respond_to_match(phase2_test.id(1), phase2_test.id(106), phase2_test.match_with(106,12), 'accepted');
select phase2_test.viewer(12);
select public.respond_to_match(phase2_test.id(1), phase2_test.id(106), phase2_test.match_with(106,12), 'accepted');
select phase2_test.check_that(public.authorize_profile_photo(phase2_test.id(1), phase2_test.id(900)), 'owner photo access');
reset role;
update public.matching_cycles set accept_until = now() - interval '10 minutes', access_until = now() - interval '1 minute'
where id = phase2_test.id(106);
set local role authenticated;
select phase2_test.viewer(11);
select phase2_test.check_that((select count(*) = 0 from public.get_match_contact(
  phase2_test.id(1), phase2_test.id(106), phase2_test.match_with(106,12))), 'final expiration revokes mutual contact');
select phase2_test.check_that(not public.authorize_profile_photo(phase2_test.id(1), phase2_test.id(900)),
  'final expiration revokes peer photo access');
set local role service_role;
select public.purge_matching_cycle(phase2_test.id(1), phase2_test.id(106));
select public.purge_matching_cycle(phase2_test.id(1), phase2_test.id(106));
select phase2_test.check_that((select published_at is not null and publication_digest is null
  from public.matching_cycles where id = phase2_test.id(106)), 'expired cycle retains its publication marker');

reset role;
select phase2_test.expect_state($test$delete from auth.users where id = phase2_test.id(12)$test$, '23503');
set local role service_role;
select public.prepare_account_deletion(phase2_test.id(12), 'retain_redacted');
select public.prepare_account_deletion(phase2_test.id(12), 'retain_redacted');
select phase2_test.expect_state(
  $test$select public.prepare_account_deletion(phase2_test.id(12), 'erase')$test$, '55000');
select phase2_test.expect_state(
  $test$select public.set_student_membership(phase2_test.id(1), phase2_test.id(12), 'active')$test$, '42501');
select phase2_test.check_that((select count(*) = 1 from public.get_photo_deletions(10)), 'photo cleanup enqueued');
select phase2_test.expect_state(
  $test$select public.complete_photo_deletion(phase2_test.id(900))$test$, '55000');

reset role;
delete from auth.users where id = phase2_test.id(12);
select phase2_test.check_that((select count(*) = 1 from public.reports
  where subject_id is null and match_id is null and reporter_id = phase2_test.id(11)), 'retained case is redacted');
select phase2_test.check_that(not exists (select from private.contact_details where user_id = phase2_test.id(12)),
  'deleted account has no contact value');
-- The HTTP suite removes the object through Storage and verifies cleanup retries.
set local role service_role;
select public.prepare_account_deletion(phase2_test.id(11), 'erase');
reset role;
select phase2_test.check_that(not exists (select from public.reports), 'explicit case erasure removes related reports');

rollback;
