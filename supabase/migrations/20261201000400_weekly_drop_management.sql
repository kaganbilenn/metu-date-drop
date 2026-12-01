alter table public.matching_cycles
  add column is_test boolean not null default false,
  add column participation_requirements text[],
  add constraint valid_cycle_participation_requirements check (
    participation_requirements is null or (
      coalesce(array_ndims(participation_requirements), 1) = 1
      and cardinality(participation_requirements) <= 16
      and array_position(participation_requirements, null) is null
    )
  );

-- Existing rows stay closed to new participation until a supported policy is set.
grant insert (is_test, participation_requirements) on public.matching_cycles to service_role;

create function private.drop_requirements_resolved(p_test boolean, p_requirements text[])
returns boolean language sql immutable set search_path = '' as $$
  -- Only explicit empty policies on test cycles are supported in this phase.
  -- Any future named requirement needs a server evaluator before it can allow entry.
  select p_test and coalesce(cardinality(p_requirements) = 0, false);
$$;

create or replace function public.set_cycle_opt_in(p_university uuid, p_cycle uuid, p_enabled boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  cycle public.matching_cycles%rowtype;
  checked_at timestamptz;
begin
  if p_enabled is null then
    raise exception 'Participation intent is required' using errcode = '22023';
  end if;

  perform private.require_active_student(p_university, caller);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, caller);

  select * into cycle from public.matching_cycles
  where (university_id, id) = (p_university, p_cycle) for share;
  checked_at := clock_timestamp();

  if not found or cycle.published_at is not null
     or checked_at < cycle.opens_at or checked_at >= cycle.closes_at then
    raise exception 'Opt-in window is closed' using errcode = '55000';
  end if;

  if p_enabled then
    if not private.drop_requirements_resolved(cycle.is_test, cycle.participation_requirements) then
      raise exception 'Participation eligibility is not resolved' using errcode = '23514';
    end if;
    insert into public.cycle_opt_ins (university_id, cycle_id, user_id, is_active)
    values (p_university, p_cycle, caller, true)
    on conflict (university_id, cycle_id, user_id) do update set is_active = true
    where not cycle_opt_ins.is_active;
  else
    -- Withdrawing remains possible during the window if the operator closes eligibility.
    update public.cycle_opt_ins set is_active = false
    where (university_id, cycle_id, user_id) = (p_university, p_cycle, caller) and is_active;
  end if;
end;
$$;

create function public.get_my_weekly_drops(p_university uuid)
returns table (
  mode public.drop_mode, cycle_id uuid, state text, joined boolean, is_test boolean,
  eligibility_resolved boolean, deadline timestamptz, server_now timestamptz, time_zone text
)
language plpgsql stable security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  checked_at timestamptz := statement_timestamp();
begin
  perform private.require_active_student(p_university, caller);

  return query
  select m.mode, c.id, s.state, coalesce(o.is_active, false), coalesce(c.is_test, false),
    private.drop_requirements_resolved(coalesce(c.is_test, false), c.participation_requirements),
    case s.state
      when 'upcoming' then c.opens_at
      when 'open' then c.closes_at
      when 'joined' then c.closes_at
      when 'closed' then c.reveals_at
      when 'awaiting_results' then case when checked_at < c.reveals_at then c.reveals_at end
      when 'revealed' then c.access_until
    end,
    checked_at, u.time_zone
  from public.universities u
  cross join unnest(enum_range(null::public.drop_mode)) m(mode)
  left join lateral (
    select candidate.* from public.matching_cycles candidate
    where candidate.university_id = u.id and candidate.mode = m.mode and candidate.access_until > checked_at
    order by (candidate.opens_at <= checked_at) desc,
      (case when candidate.opens_at <= checked_at then candidate.opens_at end) desc nulls last,
      candidate.opens_at, candidate.id
    limit 1
  ) c on true
  left join public.cycle_opt_ins o on (o.university_id, o.cycle_id, o.user_id) = (u.id, c.id, caller)
  cross join lateral (values (case
    when c.id is null then 'no_cycle'
    when checked_at < c.opens_at then 'upcoming'
    when c.published_at is not null and checked_at >= c.reveals_at then 'revealed'
    when c.published_at is not null or checked_at >= c.reveals_at then 'awaiting_results'
    when checked_at >= c.closes_at then 'closed'
    when o.is_active then 'joined'
    else 'open'
  end)) s(state)
  where u.id = p_university
  order by m.mode;
end;
$$;

revoke all on function private.drop_requirements_resolved(boolean, text[]) from public, anon, authenticated, service_role;
revoke all on function public.get_my_weekly_drops(uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_my_weekly_drops(uuid) to authenticated;
