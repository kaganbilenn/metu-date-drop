-- Serialize writes that can change eligibility, publication, or disclosure.
-- A real row update also forces stale repeatable-read transactions to retry.
create function private.lock_university(p_university uuid)
returns void language plpgsql set search_path = '' as $$
begin
  update public.universities set write_version = write_version + 1 where id = p_university;
  if not found then
    raise exception 'University unavailable' using errcode = '42501';
  end if;
end;
$$;

create function private.is_active_student(p_university uuid, p_user uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select from public.student_memberships s
    where (s.university_id, s.user_id) = (p_university, p_user) and s.state = 'active'
  );
$$;

create function private.require_active_student(p_university uuid, p_user uuid)
returns void language plpgsql set search_path = '' as $$
begin
  if not private.is_active_student(p_university, p_user) then
    raise exception 'Active membership required' using errcode = '42501';
  end if;
end;
$$;

create function private.is_blocked(p_university uuid, p_first uuid, p_second uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from public.blocks b
    where b.university_id = p_university
      and ((b.blocker_id, b.blocked_id) = (p_first, p_second)
        or (b.blocker_id, b.blocked_id) = (p_second, p_first))
  );
$$;

-- The caller holds the Auth row lock. Writing this row, even on retry, prevents
-- an old snapshot from missing a newly created membership or moderator assignment.
create function private.lock_account_lifecycle(p_user uuid)
returns text language sql set search_path = '' as $$
  insert into private.account_lifecycle (user_id) values (p_user)
  on conflict (user_id) do update set user_id = excluded.user_id
  returning deletion_disposition;
$$;

create function public.set_student_membership(
  p_university uuid, p_user uuid, p_state public.membership_state
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  student_email text;
  confirmed_at timestamptz;
begin
  -- Account operations always lock the Auth row before any university rows.
  select u.email, u.email_confirmed_at into student_email, confirmed_at
  from auth.users u where u.id = p_user for update;

  if not found or private.lock_account_lifecycle(p_user) is not null then
    raise exception 'Account unavailable' using errcode = '42501';
  end if;

  perform private.lock_university(p_university);

  if p_state = 'active' then
    if confirmed_at is null or not exists (
      select from public.university_email_domains d
      where d.university_id = p_university and d.domain = lower(split_part(student_email, '@', 2))
    ) then
      raise exception 'Confirmed university email required' using errcode = '42501';
    end if;

    insert into public.student_memberships (university_id, user_id, state, verified_at)
    values (p_university, p_user, p_state, clock_timestamp())
    on conflict (university_id, user_id) do update
      set state = excluded.state, verified_at = excluded.verified_at;
  else
    update public.student_memberships set state = p_state
    where (university_id, user_id) = (p_university, p_user);
    if not found then
      raise exception 'Membership unavailable' using errcode = '42501';
    end if;

    update public.cycle_opt_ins o set is_active = false
    from public.matching_cycles c
    where (c.university_id, c.id) = (o.university_id, o.cycle_id)
      and (o.university_id, o.user_id) = (p_university, p_user)
      and o.is_active and c.published_at is null;

    update public.matches m set invalidated_at = clock_timestamp()
    from public.match_members mm
    where (m.university_id, m.cycle_id, m.id) = (mm.university_id, mm.cycle_id, mm.match_id)
      and (mm.university_id, mm.user_id) = (p_university, p_user) and m.invalidated_at is null;
  end if;
end;
$$;

create function public.set_cycle_opt_in(p_university uuid, p_cycle uuid, p_enabled boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  cycle public.matching_cycles%rowtype;
  checked_at timestamptz;
begin
  perform private.require_active_student(p_university, caller);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, caller);
  checked_at := clock_timestamp();

  select * into cycle from public.matching_cycles
  where (university_id, id) = (p_university, p_cycle);

  if not found or cycle.published_at is not null
     or checked_at < cycle.opens_at or checked_at >= cycle.closes_at then
    raise exception 'Opt-in window is closed' using errcode = '55000';
  end if;

  insert into public.cycle_opt_ins (university_id, cycle_id, user_id, is_active)
  values (p_university, p_cycle, caller, p_enabled)
  on conflict (university_id, cycle_id, user_id) do update set is_active = excluded.is_active;
end;
$$;

create function public.publish_matches(p_university uuid, p_cycle uuid, p_pairs jsonb)
returns timestamptz language plpgsql security definer set search_path = '' as $$
declare
  cycle public.matching_cycles%rowtype;
  canonical_pairs jsonb;
  digest bytea;
  pair record;
  match_id uuid;
  checked_at timestamptz;
begin
  if jsonb_typeof(p_pairs) is distinct from 'array' then
    raise exception 'Expected an array of match pairs' using errcode = '22023';
  end if;

  select coalesce(
    jsonb_agg(jsonb_build_object('student_a', least(student_a, student_b),
      'student_b', greatest(student_a, student_b))
      order by least(student_a, student_b), greatest(student_a, student_b)), '[]'::jsonb)
  into canonical_pairs
  from jsonb_to_recordset(p_pairs) as input(student_a uuid, student_b uuid)
  having coalesce(bool_and(student_a is not null and student_b is not null and student_a <> student_b), true);

  if canonical_pairs is null then
    raise exception 'A pair requires two distinct students' using errcode = '22023';
  end if;

  digest := sha256(convert_to(canonical_pairs::text, 'UTF8'));
  perform private.lock_university(p_university);
  checked_at := clock_timestamp();
  select * into cycle from public.matching_cycles
  where (university_id, id) = (p_university, p_cycle);

  if not found then
    raise exception 'Cycle unavailable' using errcode = '55000';
  end if;
  if cycle.published_at is not null then
    if cycle.publication_digest is distinct from digest then
      raise exception 'Cycle already published' using errcode = '23505';
    end if;
    return cycle.published_at;
  end if;
  if checked_at < cycle.closes_at or checked_at >= cycle.accept_until then
    raise exception 'Publication window is closed' using errcode = '55000';
  end if;

  if exists (
    select from jsonb_to_recordset(canonical_pairs) as input(student_a uuid, student_b uuid)
    group by student_a, student_b having count(*) > 1
  ) then
    raise exception 'Duplicate match pair' using errcode = '23505';
  end if;

  if exists (
    select from jsonb_to_recordset(canonical_pairs) as input(student_a uuid, student_b uuid)
    cross join lateral (values (student_a), (student_b)) as participant(user_id)
    group by participant.user_id having count(*) > cycle.max_matches_per_student
  ) then
    raise exception 'Student result limit exceeded' using errcode = '23514';
  end if;

  for pair in select * from jsonb_to_recordset(canonical_pairs) as input(student_a uuid, student_b uuid)
  loop
    if (
      select count(*) from public.cycle_opt_ins o
      where (o.university_id, o.cycle_id) = (p_university, p_cycle)
        and o.user_id in (pair.student_a, pair.student_b) and o.is_active
    ) <> 2 or not private.is_active_student(p_university, pair.student_a)
      or not private.is_active_student(p_university, pair.student_b)
      or private.is_blocked(p_university, pair.student_a, pair.student_b) then
      raise exception 'Pair is no longer eligible' using errcode = '23514';
    end if;

    insert into public.matches (university_id, cycle_id, student_a, student_b)
    values (p_university, p_cycle, pair.student_a, pair.student_b) returning id into match_id;

    insert into public.match_members (university_id, cycle_id, match_id, user_id)
    values (p_university, p_cycle, match_id, pair.student_a),
           (p_university, p_cycle, match_id, pair.student_b);
  end loop;

  update public.matching_cycles set published_at = checked_at, publication_digest = digest
  where (university_id, id) = (p_university, p_cycle);
  return checked_at;
end;
$$;

create function public.set_student_block(p_university uuid, p_other uuid, p_blocked boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare caller uuid := auth.uid();
begin
  perform private.require_active_student(p_university, caller);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, caller);

  if p_blocked is null or p_other is null or p_other = caller then
    raise exception 'Invalid block request' using errcode = '22023';
  end if;

  if p_blocked then
    if exists (
      select from public.blocks where (university_id, blocker_id, blocked_id) = (p_university, caller, p_other)
    ) then
      return;
    end if;

    -- A student may block a counterpart even after the result expires.
    if not exists (
      select from public.match_members mine
      join public.match_members peer using (university_id, cycle_id, match_id)
      join public.matching_cycles c on (c.university_id, c.id) = (mine.university_id, mine.cycle_id)
      where mine.university_id = p_university and mine.user_id = caller and peer.user_id = p_other
        and c.published_at is not null and c.reveals_at <= clock_timestamp()
    ) then
      raise exception 'Counterpart unavailable' using errcode = '42501';
    end if;

    insert into public.blocks values (p_university, caller, p_other) on conflict do nothing;
    update public.matches set invalidated_at = clock_timestamp()
    where university_id = p_university and invalidated_at is null
      and (student_a, student_b) = (least(caller, p_other), greatest(caller, p_other));
  else
    delete from public.blocks
    where (university_id, blocker_id, blocked_id) = (p_university, caller, p_other);
  end if;
end;
$$;

-- Revoke and remove application data before the server calls the Auth Admin API.
create function public.prepare_account_deletion(p_user uuid, p_case_disposition text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  tenant uuid;
  previous_disposition text;
begin
  if p_case_disposition is null or p_case_disposition not in ('erase', 'retain_redacted') then
    raise exception 'A case disposition is required' using errcode = '22023';
  end if;

  perform from auth.users where id = p_user for update;
  if not found then
    return;
  end if;
  previous_disposition := private.lock_account_lifecycle(p_user);
  if previous_disposition is not null then
    if previous_disposition <> p_case_disposition then
      raise exception 'Account deletion already prepared with a different case disposition' using errcode = '55000';
    end if;
    return;
  end if;

  for tenant in
    select university_id from public.student_memberships where user_id = p_user
    union
    select university_id from public.university_moderators where user_id = p_user
    order by university_id
  loop
    perform private.lock_university(tenant);
  end loop;

  update private.account_lifecycle set deletion_disposition = p_case_disposition where user_id = p_user;

  if p_case_disposition = 'erase' then
    delete from public.reports where reporter_id = p_user or subject_id = p_user;
    delete from public.moderation_actions where moderator_id = p_user;
  end if;

  -- The published marker survives deletion so a retried job cannot repopulate the cycle.
  update public.matching_cycles c set publication_digest = null
  from public.match_members mm
  where (c.university_id, c.id) = (mm.university_id, mm.cycle_id) and mm.user_id = p_user;

  delete from public.matches m using public.match_members mm
  where (m.university_id, m.cycle_id, m.id) = (mm.university_id, mm.cycle_id, mm.match_id)
    and mm.user_id = p_user;

  delete from public.student_memberships where user_id = p_user;
  delete from public.university_moderators where user_id = p_user;
end;
$$;

create function public.set_university_moderator(p_university uuid, p_user uuid, p_enabled boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_enabled is null then
    raise exception 'A moderator assignment state is required' using errcode = '22023';
  end if;
  perform from auth.users where id = p_user for update;
  if not found or private.lock_account_lifecycle(p_user) is not null then
    raise exception 'Account unavailable' using errcode = '42501';
  end if;
  perform private.lock_university(p_university);
  if p_enabled then
    insert into public.university_moderators values (p_university, p_user) on conflict do nothing;
  else
    delete from public.university_moderators where (university_id, user_id) = (p_university, p_user);
  end if;
end;
$$;

create function public.purge_matching_cycle(p_university uuid, p_cycle uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.lock_university(p_university);
  -- Keep the cycle key to prevent a second publication for the same week.
  update public.matching_cycles set publication_digest = null
  where (university_id, id) = (p_university, p_cycle) and access_until <= clock_timestamp();
  if not found then
    raise exception 'Cycle has not expired or is unavailable' using errcode = '55000';
  end if;

  delete from public.matches where (university_id, cycle_id) = (p_university, p_cycle);
  delete from public.cycle_opt_ins where (university_id, cycle_id) = (p_university, p_cycle);
end;
$$;

create function public.purge_closed_reports(p_university uuid, p_closed_before timestamptz)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_closed_before is null or p_closed_before > clock_timestamp() then
    raise exception 'A past cutoff is required' using errcode = '22023';
  end if;
  perform private.lock_university(p_university);
  delete from public.reports
  where university_id = p_university and closed_at < p_closed_before;
end;
$$;

revoke all on all functions in schema private from public, anon, authenticated, service_role;

revoke all on function
  public.set_student_membership(uuid, uuid, public.membership_state),
  public.set_university_moderator(uuid, uuid, boolean),
  public.publish_matches(uuid, uuid, jsonb),
  public.prepare_account_deletion(uuid, text),
  public.purge_matching_cycle(uuid, uuid),
  public.purge_closed_reports(uuid, timestamptz)
from public, anon, authenticated, service_role;
