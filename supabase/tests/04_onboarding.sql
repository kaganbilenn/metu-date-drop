begin;

do $$
declare
  owner uuid := gen_random_uuid();
  peer uuid := gen_random_uuid();
  university uuid := gen_random_uuid();
  other uuid := gen_random_uuid();
  first_id uuid := gen_random_uuid();
  default_id uuid := gen_random_uuid();
  next_id uuid := gen_random_uuid();
  steps jsonb;
  next_steps jsonb;
  identity_step jsonb;
  state jsonb;
  reserved uuid;
  saved_photo uuid := gen_random_uuid();
  staged_photo uuid := gen_random_uuid();
  cycle uuid := gen_random_uuid();
begin
  select c.steps into strict steps from private.onboarding_configs c
  join public.universities u on u.id = c.university_id where u.slug = 'metu' and c.version = 1;

  insert into auth.users (id, email, email_confirmed_at)
  values (owner, 'owner@onboarding.example.test', now()), (peer, 'peer@onboarding.example.test', now());
  insert into public.universities (id, slug, time_zone, max_bio_length, max_profile_photos, max_profile_interests)
  values (university, 'fixture-onboarding', 'UTC', 300, 4, 10), (other, 'fixture-other-campus', 'UTC', 300, 4, 10);
  insert into public.university_email_domains
  values (university, 'onboarding.example.test'), (other, 'onboarding.example.test');
  perform public.set_student_membership(university, owner, 'active');
  perform public.set_student_membership(university, peer, 'active');
  insert into private.onboarding_configs (id, university_id, version, active, steps)
    values (first_id, university, 1, true, steps);
  insert into private.onboarding_configs (id, university_id, version, active, steps)
    values (default_id, null, 1, true, steps);
  if (private.current_onboarding(university)).id is distinct from first_id
    or (private.current_onboarding(other)).id is distinct from default_id then
    raise exception 'Campus override or default configuration resolution failed';
  end if;

  if has_table_privilege('authenticated', 'private.onboarding_drafts', 'SELECT')
    or has_function_privilege('authenticated', 'public.reserve_profile_photo(uuid,uuid)', 'EXECUTE')
    or has_function_privilege('authenticated', 'public.finish_profile_photo(uuid,uuid,uuid)', 'EXECUTE') then
    raise exception 'Drafts and photo uploads have client-accessible privileged grants';
  end if;

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', owner::text, true);
  state := public.get_my_onboarding(university);
  if (state#>>'{progress,complete}')::boolean or (state->>'revision')::integer <> 0 then
    raise exception 'A new draft must be empty and incomplete';
  end if;
  perform public.save_onboarding_step(university, first_id, 0, 'identity',
    '{"display_name":"Student fixture","department":"User-entered department","academic_year":"prep"}');
  perform public.save_onboarding_step(university, first_id, 1, 'about', '{"bio":"Saved across versions"}');
  begin
    perform public.publish_my_profile(university, first_id, 2);
    raise exception 'Incomplete publication succeeded';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_onboarding_step(university, first_id, 2, 'identity', '{"user_id":"another user"}');
    raise exception 'Mass assignment succeeded';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_onboarding_step(other, first_id, 2, 'identity', '{"display_name":"Cross campus"}');
    raise exception 'Cross-campus write succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.save_profile(university, 'Legacy bypass', null, null, true, '{}');
    raise exception 'Legacy profile RPC bypassed configured validation';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', peer::text, true);
  if public.get_my_onboarding(university)->'answers' <> '{}'::jsonb then
    raise exception 'One user saw another user''s answers';
  end if;

  execute 'reset role';
  -- Preserve the stable academic-year id while renaming, reordering and disabling choices.
  identity_step := jsonb_set(steps->0, '{questions,2,options}',
    '[{"id":"year_2","label":"Second year"},
      {"id":"prep","label":"Retired preparation","enabled":false},
      {"id":"year_1","label":"First year"},
      {"id":"new_choice","label":"New choice"}]');
  identity_step := jsonb_set(identity_step, '{questions}', jsonb_build_array(
    identity_step#>'{questions,2}', identity_step#>'{questions,0}', identity_step#>'{questions,1}',
    (steps#>'{3,questions,0}') || '{"enabled":false}'::jsonb));
  next_steps := jsonb_build_array(identity_step, steps->2, steps->1,
    '{"id":"details","title":"Extra","when":{"question":"academic_year","equals":"year_1"},
      "questions":[{"id":"reading","label":"Reading","type":"select",
        "options":[{"id":"short","label":"Short form"},{"id":"long","label":"Long form"}]}]}'::jsonb,
    '{"id":"retired","title":"Retired","enabled":false,"questions":[]}'::jsonb);
  begin
    insert into private.onboarding_configs (university_id, version, steps)
    values (university, 3, jsonb_build_array(identity_step, identity_step));
    raise exception 'Invalid configuration was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    update private.onboarding_configs set steps = next_steps where id = first_id;
    raise exception 'A version was mutable';
  exception when invalid_parameter_value then null;
  end;
  update private.onboarding_configs set active = false where id = first_id;
  insert into private.onboarding_configs (id, university_id, version, active, steps)
  values (next_id, university, 2, true, next_steps);

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', owner::text, true);
  state := public.get_my_onboarding(university);
  if state->>'id' <> next_id::text or state#>>'{answers,bio,value}' <> 'Saved across versions'
    or state#>>'{answers,academic_year,value}' <> 'prep'
    or state#>>'{answers,academic_year,labels,prep}' <> 'Hazırlık'
    or state#>>'{steps,0,questions,0,options,0,id}' <> 'year_2'
    or state#>>'{steps,0,questions,0,options,3,id}' <> 'new_choice'
    or not state#>'{progress,invalid}' ? 'academic_year'
    or state#>'{progress,visible}' <> '["identity","interests","photos"]'::jsonb then
    raise exception 'Archived draft or revised ordering was not preserved';
  end if;
  begin
    perform public.save_onboarding_step(university, first_id, 2, 'identity', '{"display_name":"Stale"}');
    raise exception 'Old config was writable';
  exception when serialization_failure then null;
  end;
  begin
    perform public.save_onboarding_step(university, next_id, 2, 'details', '{"reading":"short"}');
    raise exception 'Hidden step was writable';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_onboarding_step(university, next_id, 2, 'identity', '{"academic_year":"prep"}');
    raise exception 'Retired choice was writable';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_onboarding_step(university, next_id, 2, 'identity', '{"bio":"Disabled write"}');
    raise exception 'Disabled question was writable';
  exception when invalid_parameter_value then null;
  end;
  perform public.save_onboarding_step(university, next_id, 2, 'identity', '{"academic_year":"year_1"}');
  begin
    perform public.save_onboarding_step(university, next_id, 2, 'identity', '{"display_name":"Stale revision"}');
    raise exception 'Old draft revision was writable';
  exception when serialization_failure then null;
  end;
  if not public.get_my_onboarding(university)#>'{progress,visible}' ? 'details' then
    raise exception 'Conditional step stayed hidden';
  end if;
  perform public.save_onboarding_step(university, next_id, 3, 'details', '{"reading":"short"}');
  state := public.get_my_onboarding(university);
  if state#>>'{answers,reading,value}' <> 'short' or state#>'{progress,preview}' ? 'reading'
    or not state#>'{answers}' ? 'bio' or state#>'{progress,preview}' ? 'bio' then
    raise exception 'Private or retired answers leaked into the public projection';
  end if;

  execute 'reset role';
  reserved := public.reserve_profile_photo(university, owner);
  perform public.cancel_profile_photo(university, owner, reserved);
  update private.profile_photo_uploads set expires_at = clock_timestamp() - interval '1 minute'
  where object_key = reserved;
  if not exists (select from public.claim_profile_photo_cleanup(100) where object_key = reserved) then
    raise exception 'Expired reservation was not durably queued';
  end if;
  perform public.complete_photo_deletion(reserved);
  if exists (select from private.profile_photo_uploads where object_key = reserved)
    or exists (select from private.photo_deletions where object_key = reserved) then
    raise exception 'Completed photo cleanup left stale records';
  end if;

  insert into public.profiles (university_id, user_id, display_name, is_visible)
  values (university, owner, 'Published fixture', true);
  insert into public.profile_photos (university_id, user_id, object_key, position, is_published)
  values (university, owner, saved_photo, 0, true), (university, owner, staged_photo, 1, false);
  insert into public.matching_cycles (university_id, id, mode, week_of, opens_at, closes_at,
    reveals_at, accept_until, access_until, max_matches_per_student)
  values (university, cycle, 'date', current_date, now() - interval '2 hours', now() - interval '1 hour',
    now() - interval '59 minutes', now() + interval '1 hour', now() + interval '2 hours', 1);
  insert into public.cycle_opt_ins values (university, cycle, owner, true), (university, cycle, peer, true);
  perform public.publish_matches(university, cycle, jsonb_build_array(jsonb_build_object('student_a', owner, 'student_b', peer)));

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', peer::text, true);
  if not public.authorize_profile_photo(university, saved_photo)
    or public.authorize_profile_photo(university, staged_photo)
    or exists (select from public.profile_photos where object_key = staged_photo) then
    raise exception 'Draft photo visibility differs from the published projection';
  end if;
  begin
    perform draft_position from public.profile_photos where object_key = saved_photo;
    raise exception 'Draft ordering was readable by a counterpart';
  exception when insufficient_privilege then null;
  end;
end;
$$;

rollback;
