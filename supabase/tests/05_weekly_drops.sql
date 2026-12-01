begin;

do $$
declare
  campus uuid := gen_random_uuid();
  other_campus uuid := gen_random_uuid();
  student uuid := gen_random_uuid();
  peer uuid := gen_random_uuid();
  date_cycle uuid := gen_random_uuid();
  friend_cycle uuid := gen_random_uuid();
  foreign_cycle uuid := gen_random_uuid();
  at_time timestamptz := statement_timestamp();
begin
  insert into auth.users (id, email, email_confirmed_at) values
    (student, 'weekly-one@weekly.example.test', now()), (peer, 'weekly-two@weekly.example.test', now());
  insert into public.universities (id, slug, time_zone, max_bio_length, max_profile_photos, max_profile_interests)
  values (campus, 'weekly-fixture-a', 'Europe/Istanbul', 300, 4, 10),
    (other_campus, 'weekly-fixture-b', 'UTC', 300, 4, 10);
  insert into public.university_email_domains values
    (campus, 'weekly.example.test'), (other_campus, 'weekly.example.test');
  perform public.set_student_membership(campus, student, 'active');
  perform public.set_student_membership(campus, peer, 'active');
  perform public.set_student_membership(other_campus, peer, 'active');

  insert into public.matching_cycles (university_id, id, mode, week_of, opens_at, closes_at, reveals_at,
    accept_until, access_until, max_matches_per_student, is_test, participation_requirements)
  values (campus, date_cycle, 'date', current_date, at_time - interval '5 minutes', at_time + interval '5 minutes',
    at_time + interval '10 minutes', at_time + interval '20 minutes', at_time + interval '30 minutes', 1, true, '{}'),
  (campus, friend_cycle, 'friend', current_date, at_time + interval '1 minute', at_time + interval '5 minutes',
    at_time + interval '10 minutes', at_time + interval '20 minutes', at_time + interval '30 minutes', 1, true, null),
  (other_campus, foreign_cycle, 'date', current_date, at_time - interval '1 minute', at_time + interval '5 minutes',
    at_time + interval '10 minutes', at_time + interval '20 minutes', at_time + interval '30 minutes', 1, false, '{}');

  if has_function_privilege('anon', 'public.get_my_weekly_drops(uuid)', 'EXECUTE')
    or has_function_privilege('anon', 'public.set_cycle_opt_in(uuid,uuid,boolean)', 'EXECUTE')
    or has_table_privilege('authenticated', 'public.cycle_opt_ins', 'INSERT')
    or has_column_privilege('authenticated', 'public.matching_cycles', 'is_test', 'UPDATE') then
    raise exception 'Participation has an unauthorized write path';
  end if;

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', student::text, true);
  if not exists (select from public.get_my_weekly_drops(campus) where mode = 'date' and state = 'open'
    and eligibility_resolved and is_test and time_zone = 'Europe/Istanbul')
    or not exists (select from public.get_my_weekly_drops(campus) where mode = 'friend' and state = 'upcoming'
    and not eligibility_resolved and deadline = at_time + interval '1 minute') then
    raise exception 'Open and upcoming states, timezone, or deadline mismatch';
  end if;

  perform public.set_cycle_opt_in(campus, date_cycle, true);
  perform public.set_cycle_opt_in(campus, date_cycle, true);
  if (select count(*) from public.cycle_opt_ins where cycle_id = date_cycle and is_active) <> 1
    or not exists (select from public.get_my_weekly_drops(campus) where mode = 'date' and state = 'joined') then
    raise exception 'An eligible test join must be independent of profile data and idempotent';
  end if;
  begin
    perform public.set_cycle_opt_in(campus, friend_cycle, true);
    raise exception 'An upcoming cycle was writable';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.set_cycle_opt_in(other_campus, foreign_cycle, true);
    raise exception 'Cross-campus join succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform from public.get_my_weekly_drops(other_campus);
    raise exception 'Cross-campus read succeeded';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', peer::text, true);
  if not exists (select from public.get_my_weekly_drops(campus) where mode = 'date' and state = 'open' and not joined)
    or not exists (select from public.get_my_weekly_drops(other_campus) where mode = 'friend' and state = 'no_cycle') then
    raise exception 'Another student saw a join or a missing cycle was not reported';
  end if;
  begin
    perform public.set_cycle_opt_in(other_campus, foreign_cycle, true);
    raise exception 'A non-test cycle was enabled';
  exception when check_violation then null;
  end;

  execute 'reset role';
  update public.matching_cycles set opens_at = at_time - interval '1 second'
  where id = friend_cycle; -- Keep Friend Drop requirements unresolved.
  update public.matching_cycles set participation_requirements = array['questionnaire_v1'] where id = date_cycle;

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', student::text, true);
  begin
    perform public.set_cycle_opt_in(campus, friend_cycle, true);
    raise exception 'Missing eligibility did not fail closed';
  exception when check_violation then null;
  end;
  begin
    perform public.set_cycle_opt_in(campus, date_cycle, true);
    raise exception 'An unsupported requirement did not fail closed';
  exception when check_violation then null;
  end;
  perform public.set_cycle_opt_in(campus, date_cycle, false);
  perform public.set_cycle_opt_in(campus, date_cycle, false);
  if exists (select from public.cycle_opt_ins where is_active) then
    raise exception 'Idempotent withdrawal must still work after eligibility is disabled';
  end if;

  execute 'reset role';
  update public.matching_cycles set participation_requirements = '{}' where id = friend_cycle;
  update public.matching_cycles set closes_at = at_time where id = date_cycle;

  execute 'set local role authenticated';
  if not exists (select from public.get_my_weekly_drops(campus) where mode = 'date' and state = 'closed') then
    raise exception 'The closing timestamp must be exclusive';
  end if;
  begin
    perform public.set_cycle_opt_in(campus, date_cycle, false);
    raise exception 'Withdrawal succeeded after cutoff';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform public.set_cycle_opt_in(campus, friend_cycle, true);
  if not exists (select from public.get_my_weekly_drops(campus) where mode = 'friend' and state = 'joined') then
    raise exception 'Closing Date Drop affected Friend Drop participation';
  end if;

  execute 'reset role';
  update public.matching_cycles set reveals_at = at_time where id = date_cycle;
  execute 'set local role authenticated';
  if not exists (select from public.get_my_weekly_drops(campus) where mode = 'date' and state = 'awaiting_results' and deadline is null) then
    raise exception 'An unpublished cycle must await results after scheduled reveal';
  end if;
  execute 'reset role';
  -- A synthetic publication marker verifies presentation without creating a match.
  update public.matching_cycles set published_at = at_time where id = date_cycle;
  execute 'set local role authenticated';
  if not exists (select from public.get_my_weekly_drops(campus) where mode = 'date' and state = 'revealed') then
    raise exception 'A published cycle did not reveal at its timestamp';
  end if;
  execute 'reset role';
  perform public.set_student_membership(campus, student, 'suspended');
  execute 'set local role authenticated';
  begin
    perform public.set_cycle_opt_in(campus, friend_cycle, true);
    raise exception 'Suspended student could join';
  exception when insufficient_privilege then null;
  end;
  begin
    perform from public.get_my_weekly_drops(campus);
    raise exception 'Suspended student could read the dashboard RPC';
  exception when insufficient_privilege then null;
  end;
end;
$$;

rollback;
