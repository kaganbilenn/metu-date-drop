alter table public.profiles
  alter column display_name drop not null,
  add column academic_year text,
  add constraint visible_profile_has_name check (not is_visible or btrim(display_name) is not null);

alter table public.profile_photos
  add column is_published boolean not null default true,
  add column draft_position integer check (draft_position >= 0),
  drop constraint profile_photos_university_id_user_id_position_key,
  add constraint profile_photos_university_id_user_id_position_key
    unique (university_id, user_id, position) deferrable initially immediate;

alter table public.universities
  add column min_profile_photos integer not null default 0,
  add column min_profile_interests integer not null default 0,
  add constraint valid_profile_minimums check (
    min_profile_photos between 0 and max_profile_photos
    and min_profile_interests between 0 and max_profile_interests
  );

-- Scope NULL is a fallback. Each campus may activate its own complete version.
create table private.onboarding_configs (
  id uuid primary key default gen_random_uuid(),
  university_id uuid references public.universities,
  version integer not null check (version > 0),
  active boolean not null default false,
  steps jsonb not null,
  unique nulls not distinct (university_id, version)
);
create unique index one_active_onboarding_per_scope
  on private.onboarding_configs (university_id) nulls not distinct where active;

create table private.onboarding_drafts (
  university_id uuid not null,
  user_id uuid not null,
  revision bigint not null default 1,
  -- Each entry keeps its stable value and a snapshot of its choice labels.
  answers jsonb not null check (jsonb_typeof(answers) = 'object'),
  primary key (university_id, user_id),
  foreign key (university_id, user_id) references public.student_memberships on delete cascade
);

alter table private.onboarding_configs enable row level security;
alter table private.onboarding_drafts enable row level security;
revoke all on private.onboarding_configs, private.onboarding_drafts from public, anon, authenticated, service_role;

create function private.validate_onboarding_config()
returns trigger language plpgsql set search_path = '' as $$
declare
  step jsonb;
  question jsonb;
  choice jsonb;
  condition jsonb;
  step_ids text[] := '{}';
  question_ids text[] := '{}';
  choice_ids text[];
  condition_sources jsonb := '{}';
  kind text;
  id text;
  has_name boolean := false;
begin
  if tg_op = 'UPDATE' then
    if (new.id, new.university_id, new.version, new.steps)
      is distinct from (old.id, old.university_id, old.version, old.steps) then
      raise exception 'Publish a new onboarding version to change its definition' using errcode = '22023';
    end if;
    return new;
  end if;

  if jsonb_typeof(new.steps) is distinct from 'array' or octet_length(new.steps::text) > 65536 then
    raise exception 'Invalid onboarding steps' using errcode = '22023';
  end if;
  if jsonb_array_length(new.steps) not between 1 and 12 then
    raise exception 'Invalid number of steps' using errcode = '22023';
  end if;

  for step in select value from jsonb_array_elements(new.steps)
  loop
    id := step->>'id';
    if jsonb_typeof(step) is distinct from 'object'
      or coalesce(id, '') !~ '^[a-z][a-z0-9_]{0,47}$' or id = any(step_ids)
      or jsonb_typeof(step->'title') is distinct from 'string'
      or length(btrim(step->>'title')) not between 1 and 100
      or (step ? 'enabled' and jsonb_typeof(step->'enabled') <> 'boolean')
      or jsonb_typeof(step->'questions') is distinct from 'array' then
      raise exception 'Invalid or duplicate onboarding step' using errcode = '22023';
    end if;
    step_ids := array_append(step_ids, id);
    condition := step->'when';
    if condition is not null and (
      jsonb_typeof(condition) <> 'object'
      or not coalesce((condition_sources->(condition->>'question')) ? (condition->>'equals'), false)
    ) then
      raise exception 'Conditions must reference an enabled choice in an earlier unconditional select' using errcode = '22023';
    end if;

    for question in select value from jsonb_array_elements(step->'questions')
    loop
      id := question->>'id';
      kind := question->>'type';
      if jsonb_typeof(question) is distinct from 'object'
        or coalesce(id, '') !~ '^[a-z][a-z0-9_]{0,47}$' or id = any(question_ids)
        or coalesce(kind, '') not in ('text', 'textarea', 'select', 'multi_select', 'photos')
        or jsonb_typeof(question->'label') is distinct from 'string'
        or length(btrim(question->>'label')) not between 1 and 120
        or (question ? 'enabled' and jsonb_typeof(question->'enabled') <> 'boolean')
        or (question ? 'required' and jsonb_typeof(question->'required') <> 'boolean') then
        raise exception 'Invalid or duplicate onboarding question' using errcode = '22023';
      end if;
      question_ids := array_append(question_ids, id);
      if cardinality(question_ids) > 30 or
        (id = 'display_name' and kind <> 'text') or
        (id = 'department' and kind not in ('text', 'select')) or
        (id = 'academic_year' and kind <> 'select') or
        (id = 'bio' and kind <> 'textarea') or
        (id = 'interests' and kind <> 'multi_select') or
        ((id = 'photos') <> (kind = 'photos')) then
        raise exception 'Invalid profile field type or question count' using errcode = '22023';
      end if;
      if id = 'display_name' then
        has_name := condition is null and coalesce((step->>'enabled')::boolean, true)
          and coalesce((question->>'enabled')::boolean, true) and coalesce((question->>'required')::boolean, false);
      end if;

      if kind in ('text', 'textarea', 'multi_select') then
        if jsonb_typeof(question->'max') is distinct from 'number'
          or coalesce(question->>'max', '') !~ '^[0-9]{1,4}$'
          or (question->>'max')::integer not between 1 and (case when kind = 'multi_select' then 100 else 3000 end) then
          raise exception 'Invalid answer limit' using errcode = '22023';
        end if;
      end if;
      if question ? 'min' and (kind <> 'multi_select' or jsonb_typeof(question->'min') <> 'number'
        or coalesce(question->>'min', '') !~ '^[0-9]{1,3}$'
        or (question->>'min')::integer not between 0 and (question->>'max')::integer) then
        raise exception 'Invalid minimum response count' using errcode = '22023';
      end if;

      if kind in ('select', 'multi_select') then
        if jsonb_typeof(question->'options') is distinct from 'array' then
          raise exception 'Choices are required for selection questions' using errcode = '22023';
        end if;
        if jsonb_array_length(question->'options') not between 1 and 100 then
          raise exception 'Invalid number of choices' using errcode = '22023';
        end if;
        choice_ids := '{}';
        for choice in select value from jsonb_array_elements(question->'options')
        loop
          if jsonb_typeof(choice) is distinct from 'object'
            or jsonb_typeof(choice->'id') is distinct from 'string'
            or coalesce(choice->>'id', '') !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
            or choice->>'id' = any(choice_ids)
            or jsonb_typeof(choice->'label') is distinct from 'string'
            or length(btrim(choice->>'label')) not between 1 and 100
            or (choice ? 'enabled' and jsonb_typeof(choice->'enabled') <> 'boolean')
            or (id = 'interests' and not exists (
              select from public.interests i where i.id::text = choice->>'id'
            )) then
            raise exception 'Invalid or duplicate catalog choice' using errcode = '22023';
          end if;
          choice_ids := array_append(choice_ids, choice->>'id');
        end loop;
      end if;
    end loop;

    if condition is null and coalesce((step->>'enabled')::boolean, true) then
      select condition_sources || coalesce(jsonb_object_agg(q->>'id', (
        select coalesce(jsonb_agg(c->'id'), '[]') from jsonb_array_elements(q->'options') c
        where coalesce((c->>'enabled')::boolean, true)
      )), '{}')
      into condition_sources
      from jsonb_array_elements(step->'questions') q
      where q->>'type' = 'select' and coalesce((q->>'enabled')::boolean, true);
    end if;
  end loop;

  if not has_name then
    raise exception 'Display name must remain an enabled unconditional required question' using errcode = '22023';
  end if;
  return new;
end;
$$;

create trigger validate_onboarding_config before insert or update on private.onboarding_configs
  for each row execute function private.validate_onboarding_config();

create function private.current_onboarding(p_university uuid)
returns private.onboarding_configs language sql stable set search_path = '' as $$
  select cfg from private.onboarding_configs cfg
  where cfg.active and (cfg.university_id = p_university or cfg.university_id is null)
  order by cfg.university_id nulls last limit 1;
$$;

create function private.onboarding_limits(p_university uuid)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'min_photos', min_profile_photos, 'max_photos', least(max_profile_photos, 24),
    'min_interests', min_profile_interests, 'max_interests', least(max_profile_interests, 100),
    'max_bio', least(max_bio_length, 3000)
  ) from public.universities where id = p_university;
$$;

create function private.onboarding_step_visible(step jsonb, answers jsonb)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce((step->>'enabled')::boolean, true)
    and (not step ? 'when' or coalesce(
      answers->(step#>>'{when,question}')->>'value' = step#>>'{when,equals}', false
    ));
$$;

create function private.valid_onboarding_answer(question jsonb, answer jsonb, limits jsonb)
returns boolean language plpgsql immutable set search_path = '' as $$
declare
  kind text := question->>'type';
  maximum integer := (question->>'max')::integer;
begin
  if answer is null or answer = 'null'::jsonb then
    return true;
  end if;
  if question->>'id' = 'bio' then
    maximum := least(maximum, (limits->>'max_bio')::integer);
  elsif question->>'id' = 'interests' then
    maximum := least(maximum, (limits->>'max_interests')::integer);
  end if;

  case kind
    when 'text', 'textarea' then
      return jsonb_typeof(answer) = 'string' and length(answer#>>'{}') between 1 and maximum;
    when 'select' then
      return jsonb_typeof(answer) = 'string' and exists (
        select from jsonb_array_elements(question->'options') c
        where c->'id' = answer and coalesce((c->>'enabled')::boolean, true)
      );
    when 'multi_select' then
      if jsonb_typeof(answer) <> 'array' or jsonb_array_length(answer) > maximum then
        return false;
      end if;
      return not exists (
        select from jsonb_array_elements(answer) a
        where not exists (
          select from jsonb_array_elements(question->'options') c
          where c->'id' = a and coalesce((c->>'enabled')::boolean, true)
        )
      ) and (select count(distinct a) from jsonb_array_elements(answer) a) = jsonb_array_length(answer);
    else
      return false;
  end case;
end;
$$;

create function private.onboarding_answers(p_university uuid, p_user uuid)
returns jsonb language sql stable set search_path = '' as $$
  select coalesce(
    (select answers from private.onboarding_drafts where (university_id, user_id) = (p_university, p_user)),
    (select jsonb_object_agg(a.id, jsonb_build_object('value', a.value))
      from public.profiles p
      cross join lateral (values ('display_name', to_jsonb(p.display_name)),
        ('department', to_jsonb(p.department)), ('academic_year', to_jsonb(p.academic_year)), ('bio', to_jsonb(p.bio)),
        ('interests', (select jsonb_agg(i.interest_id order by i.interest_id) from public.profile_interests i
          where (i.university_id, i.user_id) = (p_university, p_user)))) a(id, value)
      where (p.university_id, p.user_id) = (p_university, p_user) and a.value is not null),
    '{}'
  );
$$;

create function private.onboarding_progress(steps jsonb, answers jsonb, limits jsonb, photo_count integer)
returns jsonb language plpgsql immutable set search_path = '' as $$
declare
  step jsonb;
  q jsonb;
  choice jsonb;
  answer jsonb;
  id text;
  label text;
  minimum integer;
  has_answer boolean;
  total integer := 0;
  completed integer := 0;
  invalid jsonb := '[]';
  preview jsonb := '{}';
  visible jsonb := '[]';
begin
  for step in select value from jsonb_array_elements(steps)
  loop
    if not private.onboarding_step_visible(step, answers) then continue; end if;
    visible := visible || jsonb_build_array(step->>'id');

    for q in select value from jsonb_array_elements(step->'questions')
      where coalesce((value->>'enabled')::boolean, true)
    loop
      id := q->>'id';
      answer := answers->id->'value';
      has_answer := answer is not null and answer <> 'null'::jsonb;
      if id = 'photos' then
        has_answer := photo_count between (limits->>'min_photos')::integer and (limits->>'max_photos')::integer;
        preview := preview || '{"show_photos":true}';
      elsif has_answer and not private.valid_onboarding_answer(q, answer, limits) then
        invalid := invalid || jsonb_build_array(id);
        has_answer := false;
      elsif has_answer then
        if q->>'type' = 'multi_select' then
          minimum := coalesce((q->>'min')::integer, 1);
          if id = 'interests' then
            minimum := greatest(minimum, (limits->>'min_interests')::integer);
            preview := preview || jsonb_build_object('interests', answer, 'interest_labels', coalesce((
              select jsonb_agg(c->>'label' order by a.ord)
              from jsonb_array_elements(answer) with ordinality a(value, ord)
              join jsonb_array_elements(q->'options') c on c->'id' = a.value
            ), '[]'));
          end if;
          has_answer := jsonb_array_length(answer) >= minimum;
        elsif id in ('display_name', 'department', 'academic_year', 'bio') then
          label := answer #>> '{}';
          if q->>'type' = 'select' then
            select c into choice from jsonb_array_elements(q->'options') c where c->'id' = answer;
            label := choice->>'label';
          end if;
          preview := preview || jsonb_build_object(id, label);
        end if;
      end if;
      if coalesce((q->>'required')::boolean, false) then
        total := total + 1;
        if has_answer then completed := completed + 1; end if;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('completed', completed, 'total', total, 'complete', completed = total,
    'invalid', invalid, 'preview', preview, 'visible', visible);
end;
$$;

create function public.get_my_onboarding(p_university uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  cfg private.onboarding_configs := private.current_onboarding(p_university);
  answers jsonb;
  photos jsonb;
  limits jsonb;
begin
  perform private.require_active_student(p_university, caller);
  if cfg.id is null then return null; end if;
  answers := private.onboarding_answers(p_university, caller);
  limits := private.onboarding_limits(p_university);
  select coalesce(jsonb_agg(jsonb_build_object('id', object_key, 'published', is_published)
    order by coalesce(draft_position, position), position), '[]')
  into photos from public.profile_photos where (university_id, user_id) = (p_university, caller);
  return jsonb_build_object(
    'id', cfg.id, 'version', cfg.version, 'steps', cfg.steps, 'answers', answers, 'limits', limits,
    'photos', photos, 'revision', coalesce((select revision from private.onboarding_drafts
      where (university_id, user_id) = (p_university, caller)), 0),
    'progress', private.onboarding_progress(cfg.steps, answers, limits, jsonb_array_length(photos))
  );
end;
$$;

-- All writes share the university lock with membership revocation and media changes.
create function private.lock_onboarding(p_university uuid, p_version uuid, p_revision bigint)
returns private.onboarding_configs language plpgsql set search_path = '' as $$
declare
  caller uuid := auth.uid();
  cfg private.onboarding_configs;
  revision_now bigint;
begin
  perform private.require_active_student(p_university, caller);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, caller);
  lock table private.onboarding_configs in share mode;
  cfg := private.current_onboarding(p_university);
  select revision into revision_now from private.onboarding_drafts
  where (university_id, user_id) = (p_university, caller);
  if cfg.id is null or cfg.id is distinct from p_version or coalesce(revision_now, 0) is distinct from p_revision then
    raise exception 'Reload the updated onboarding draft' using errcode = '40001';
  end if;
  return cfg;
end;
$$;

create function public.save_onboarding_step(
  p_university uuid, p_version uuid, p_revision bigint, p_step text, p_patch jsonb
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  cfg private.onboarding_configs := private.lock_onboarding(p_university, p_version, p_revision);
  answers jsonb := private.onboarding_answers(p_university, caller);
  limits jsonb := private.onboarding_limits(p_university);
  step jsonb;
  q jsonb;
  entry record;
  answer jsonb;
  labels jsonb;
begin
  if jsonb_typeof(p_patch) is distinct from 'object' or octet_length(p_patch::text) > 16384 then
    raise exception 'Invalid onboarding patch' using errcode = '22023';
  end if;
  select s into step from jsonb_array_elements(cfg.steps) s
  where s->>'id' = p_step and private.onboarding_step_visible(s, answers);
  if not found then raise exception 'Step unavailable' using errcode = '22023'; end if;

  for entry in select * from jsonb_each(p_patch)
  loop
    select c into q from jsonb_array_elements(step->'questions') c
    where c->>'id' = entry.key and c->>'type' <> 'photos' and coalesce((c->>'enabled')::boolean, true);
    if not found then raise exception 'Question unavailable' using errcode = '22023'; end if;
    answer := entry.value;
    if q->>'type' in ('text', 'textarea') and jsonb_typeof(answer) = 'string' then
      answer := coalesce(to_jsonb(nullif(btrim(answer#>>'{}'), '')), 'null');
    end if;
    if not private.valid_onboarding_answer(q, answer, limits) then
      raise exception 'Invalid answer' using errcode = '22023';
    end if;
    if answer = 'null'::jsonb then
      answers := answers - entry.key;
    else
      select coalesce(jsonb_object_agg(c->>'id', c->>'label'), '{}') into labels
      from jsonb_array_elements(coalesce(q->'options', '[]')) c
      where c->'id' = answer or (jsonb_typeof(answer) = 'array' and answer ? (c->>'id'));
      answers := jsonb_set(answers, array[entry.key], jsonb_build_object('value', answer, 'labels', labels));
    end if;
  end loop;

  insert into private.onboarding_drafts (university_id, user_id, answers)
  values (p_university, caller, answers)
  on conflict (university_id, user_id) do update
    set answers = excluded.answers, revision = onboarding_drafts.revision + 1;
end;
$$;

create function public.publish_my_profile(p_university uuid, p_version uuid, p_revision bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  cfg private.onboarding_configs := private.lock_onboarding(p_university, p_version, p_revision);
  answers jsonb := private.onboarding_answers(p_university, caller);
  limits jsonb := private.onboarding_limits(p_university);
  report jsonb;
  preview jsonb;
  photo_count integer;
begin
  select count(*) into photo_count from public.profile_photos where (university_id, user_id) = (p_university, caller);
  report := private.onboarding_progress(cfg.steps, answers, limits, photo_count);
  preview := report->'preview';
  if not (report->>'complete')::boolean or jsonb_array_length(report->'invalid') <> 0
    or photo_count > (limits->>'max_photos')::integer or nullif(btrim(preview->>'display_name'), '') is null then
    raise exception 'Complete the profile before publishing' using errcode = '22023';
  end if;

  -- Materialize legacy answers before replacing the public projection.
  insert into private.onboarding_drafts (university_id, user_id, answers)
  values (p_university, caller, answers)
  on conflict (university_id, user_id) do nothing;

  insert into public.profiles (university_id, user_id, display_name, department, academic_year, bio, is_visible)
  values (p_university, caller, preview->>'display_name', preview->>'department',
    preview->>'academic_year', preview->>'bio', true)
  on conflict (university_id, user_id) do update set display_name = excluded.display_name,
    department = excluded.department, academic_year = excluded.academic_year, bio = excluded.bio, is_visible = true;

  delete from public.profile_interests where (university_id, user_id) = (p_university, caller);
  insert into public.profile_interests (university_id, user_id, interest_id)
    select p_university, caller, a::uuid from jsonb_array_elements_text(coalesce(preview->'interests', '[]')) a;
  with ordered as (
    select object_key, row_number() over (order by coalesce(draft_position, position), position) - 1 as new_position
    from public.profile_photos where (university_id, user_id) = (p_university, caller)
  )
  update public.profile_photos p set position = ordered.new_position, draft_position = null,
    is_published = coalesce((preview->>'show_photos')::boolean, false)
  from ordered where p.object_key = ordered.object_key;
end;
$$;

-- Keep older campuses compatible while forcing configured campuses through validated drafts.
create or replace function public.save_profile(
  p_university uuid, p_display_name text, p_department text, p_bio text,
  p_visible boolean, p_interests uuid[]
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  limits public.universities%rowtype;
begin
  perform private.require_active_student(p_university, caller);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, caller);

  lock table private.onboarding_configs in share mode;
  if exists (select from private.onboarding_configs
    where university_id = p_university or university_id is null) then
    raise exception 'Use validated onboarding for this university' using errcode = '42501';
  end if;
  select * into limits from public.universities where id = p_university;
  if p_display_name is null or p_interests is null or cardinality(p_interests) > limits.max_profile_interests
    or length(p_bio) > limits.max_bio_length then
    raise exception 'Profile limits exceeded' using errcode = '22023';
  end if;

  insert into public.profiles (university_id, user_id, display_name, department, bio, is_visible)
  values (p_university, caller, p_display_name, p_department, p_bio, p_visible)
  on conflict (university_id, user_id) do update set
    display_name = excluded.display_name, department = excluded.department,
    bio = excluded.bio, is_visible = excluded.is_visible;

  delete from public.profile_interests where (university_id, user_id) = (p_university, caller);
  insert into public.profile_interests (university_id, user_id, interest_id)
  select p_university, caller, interest from unnest(p_interests) as input(interest);
end;
$$;

revoke all on function private.validate_onboarding_config(), private.current_onboarding(uuid),
  private.onboarding_limits(uuid), private.onboarding_step_visible(jsonb,jsonb),
  private.valid_onboarding_answer(jsonb,jsonb,jsonb), private.onboarding_answers(uuid,uuid),
  private.onboarding_progress(jsonb,jsonb,jsonb,integer), private.lock_onboarding(uuid,uuid,bigint)
  from public, anon, authenticated, service_role;
revoke all on function public.get_my_onboarding(uuid), public.save_onboarding_step(uuid,uuid,bigint,text,jsonb),
  public.publish_my_profile(uuid,uuid,bigint) from public, anon, authenticated, service_role;
grant execute on function public.get_my_onboarding(uuid), public.save_onboarding_step(uuid,uuid,bigint,text,jsonb),
  public.publish_my_profile(uuid,uuid,bigint) to authenticated;
