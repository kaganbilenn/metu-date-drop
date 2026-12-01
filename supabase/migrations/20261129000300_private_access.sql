create function private.visible_matches(p_university uuid, p_user uuid, p_at timestamptz)
returns table (
  cycle_id uuid, match_id uuid, counterpart_id uuid,
  own_decision public.match_decision, mutual boolean
)
language sql stable set search_path = '' as $$
  select m.cycle_id, m.id, peer.user_id, mine.decision,
    mine.decision = 'accepted' and peer.decision = 'accepted'
  from public.match_members mine
  join public.match_members peer using (university_id, cycle_id, match_id)
  join public.matches m on (m.university_id, m.cycle_id, m.id) =
    (mine.university_id, mine.cycle_id, mine.match_id)
  join public.matching_cycles c on (c.university_id, c.id) = (mine.university_id, mine.cycle_id)
  where mine.university_id = p_university and mine.user_id = p_user and peer.user_id <> mine.user_id
    and m.invalidated_at is null and c.published_at is not null and c.reveals_at <= p_at
    and p_at < c.access_until and mine.decision <> 'declined' and peer.decision <> 'declined'
    and (p_at < c.accept_until or (mine.decision = 'accepted' and peer.decision = 'accepted'))
    and private.is_active_student(p_university, p_user)
    and private.is_active_student(p_university, peer.user_id)
    and not private.is_blocked(p_university, p_user, peer.user_id);
$$;

-- Owned by the migration role. The helper reads the underlying tables without
-- invoking the profile policies again. The viewer always comes from Auth.
create function private.can_view_profile(p_university uuid, p_owner uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when auth.uid() = p_owner then private.is_active_student(p_university, p_owner)
    else exists (
      select from public.profiles p
      where (p.university_id, p.user_id) = (p_university, p_owner) and p.is_visible
        and exists (
          select from private.visible_matches(p_university, auth.uid(), statement_timestamp()) m
          where m.counterpart_id = p_owner
        )
    ) end;
$$;

create function public.get_my_matches(p_university uuid)
returns table (
  cycle_id uuid, match_id uuid, counterpart_id uuid,
  own_decision public.match_decision, mutual boolean
)
language sql stable security definer set search_path = '' as $$
  select * from private.visible_matches(p_university, auth.uid(), statement_timestamp());
$$;

create function public.respond_to_match(
  p_university uuid, p_cycle uuid, p_match uuid, p_decision public.match_decision
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  current_decision public.match_decision;
  checked_at timestamptz;
begin
  if p_decision is null or p_decision = 'pending' then
    raise exception 'An acceptance or decline is required' using errcode = '22023';
  end if;

  perform private.require_active_student(p_university, caller);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, caller);
  checked_at := clock_timestamp();

  select mm.decision into current_decision from public.match_members mm
  where (mm.university_id, mm.cycle_id, mm.match_id, mm.user_id) = (p_university, p_cycle, p_match, caller);

  if current_decision = p_decision then
    return;
  end if;
  if current_decision is distinct from 'pending'::public.match_decision or not exists (
    select from private.visible_matches(p_university, caller, checked_at) m
    where (m.cycle_id, m.match_id) = (p_cycle, p_match)
  ) then
    raise exception 'Match response unavailable' using errcode = '42501';
  end if;

  update public.match_members set decision = p_decision, responded_at = checked_at
  where (university_id, cycle_id, match_id, user_id) = (p_university, p_cycle, p_match, caller);
end;
$$;

create function public.save_profile(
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

  select * into limits from public.universities where id = p_university;
  if p_interests is null or cardinality(p_interests) > limits.max_profile_interests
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

create function public.set_my_contact(p_university uuid, p_channel text, p_value text)
returns void language plpgsql security definer set search_path = '' as $$
declare caller uuid := auth.uid();
begin
  perform private.require_active_student(p_university, caller);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, caller);

  if p_value is null and p_channel is null then
    delete from private.contact_details where (university_id, user_id) = (p_university, caller);
  else
    insert into private.contact_details (university_id, user_id, channel, contact_value)
    values (p_university, caller, p_channel, p_value)
    on conflict (university_id, user_id) do update
      set channel = excluded.channel, contact_value = excluded.contact_value;
  end if;
end;
$$;

create function public.get_my_contact(p_university uuid)
returns table (channel text, contact_value text)
language sql stable security definer set search_path = '' as $$
  select d.channel, d.contact_value from private.contact_details d
  where (d.university_id, d.user_id) = (p_university, auth.uid())
    and private.is_active_student(p_university, auth.uid());
$$;

create function public.get_match_contact(p_university uuid, p_cycle uuid, p_match uuid)
returns table (channel text, contact_value text)
language sql stable security definer set search_path = '' as $$
  select d.channel, d.contact_value
  from private.visible_matches(p_university, auth.uid(), statement_timestamp()) m
  join private.contact_details d on (d.university_id, d.user_id) = (p_university, m.counterpart_id)
  where (m.cycle_id, m.match_id) = (p_cycle, p_match) and m.mutual;
$$;

insert into storage.buckets (id, name, public)
values ('profile-photos', 'profile-photos', false);

-- Browser sessions cannot read, upload, or sign URLs in this bucket, even if
-- an unrelated permissive Storage policy is added later.
create policy profile_bucket_server_only on storage.objects as restrictive
for all to anon, authenticated
using (bucket_id <> 'profile-photos') with check (bucket_id <> 'profile-photos');

create function public.register_profile_photo(
  p_university uuid, p_user uuid, p_object_key uuid, p_position integer
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, p_user);

  if exists (
    select from public.profile_photos
    where (object_key, university_id, user_id, position) = (p_object_key, p_university, p_user, p_position)
  ) then
    return;
  end if;

  if exists (select from private.photo_deletions where object_key = p_object_key)
    or not exists (
      select from storage.objects where bucket_id = 'profile-photos' and name = p_object_key::text
    ) then
    raise exception 'Photo unavailable' using errcode = '55000';
  end if;

  if (
    select count(*) from public.profile_photos where (university_id, user_id) = (p_university, p_user)
  ) >= (select max_profile_photos from public.universities where id = p_university) then
    raise exception 'Profile photo limit exceeded' using errcode = '22023';
  end if;

  insert into public.profile_photos (object_key, university_id, user_id, position)
  values (p_object_key, p_university, p_user, p_position);
end;
$$;

create function public.remove_profile_photo(p_university uuid, p_object_key uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare caller uuid := auth.uid();
begin
  perform private.require_active_student(p_university, caller);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, caller);

  delete from public.profile_photos
  where (university_id, user_id, object_key) = (p_university, caller, p_object_key);
end;
$$;

create function public.authorize_profile_photo(p_university uuid, p_object_key uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select from public.profile_photos p
    where (p.university_id, p.object_key) = (p_university, p_object_key)
      and private.can_view_profile(p_university, p.user_id)
  );
$$;

create function public.get_photo_deletions(p_limit integer)
returns table (object_key uuid)
language sql stable security definer set search_path = '' as $$
  select d.object_key from private.photo_deletions d
  where p_limit > 0 order by d.queued_at, d.object_key limit greatest(p_limit, 0);
$$;

create function public.complete_photo_deletion(p_object_key uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if exists (
    select from storage.objects where bucket_id = 'profile-photos' and name = p_object_key::text
  ) then
    raise exception 'Delete the object through the Storage API before acknowledging' using errcode = '55000';
  end if;
  delete from private.photo_deletions where object_key = p_object_key;
end;
$$;

create function public.file_match_report(p_university uuid, p_cycle uuid, p_match uuid, p_reason_code text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  counterpart uuid;
  report_id uuid;
begin
  perform private.require_active_student(p_university, caller);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, caller);

  select peer.user_id into counterpart from public.match_members mine
  join public.match_members peer using (university_id, cycle_id, match_id)
  join public.matching_cycles c on (c.university_id, c.id) = (mine.university_id, mine.cycle_id)
  where (mine.university_id, mine.cycle_id, mine.match_id, mine.user_id) =
    (p_university, p_cycle, p_match, caller)
    and peer.user_id <> caller and c.published_at is not null and c.reveals_at <= clock_timestamp();

  if not found then
    raise exception 'Report target unavailable' using errcode = '42501';
  end if;

  select id into report_id from public.reports
  where (university_id, cycle_id, match_id, reporter_id) = (p_university, p_cycle, p_match, caller);
  if found then
    return report_id;
  end if;

  insert into public.reports (university_id, cycle_id, match_id, reporter_id, subject_id, reason_code)
  values (p_university, p_cycle, p_match, caller, counterpart, p_reason_code)
  returning id into report_id;
  return report_id;
end;
$$;

create function public.get_my_reports(p_university uuid)
returns table (id uuid, status text, created_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select r.id, r.status, r.created_at from public.reports r
  where (r.university_id, r.reporter_id) = (p_university, auth.uid())
    and private.is_active_student(p_university, auth.uid());
$$;

create function public.set_report_closed(p_university uuid, p_report uuid, p_closed boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare
  caller uuid := auth.uid();
  current_status text;
  next_status text := case when p_closed then 'closed' else 'open' end;
begin
  if p_closed is null or not exists (
    select from public.university_moderators where (university_id, user_id) = (p_university, caller)
  ) then
    raise exception 'Moderator access required' using errcode = '42501';
  end if;

  perform private.lock_university(p_university);
  perform from public.university_moderators
  where (university_id, user_id) = (p_university, caller) for key share;
  if not found then
    raise exception 'Moderator access required' using errcode = '42501';
  end if;

  select status into current_status from public.reports where (university_id, id) = (p_university, p_report);
  if not found then
    raise exception 'Report unavailable' using errcode = '42501';
  end if;
  if current_status = next_status then
    return;
  end if;

  update public.reports set status = next_status, closed_at = case when p_closed then clock_timestamp() end
  where (university_id, id) = (p_university, p_report);

  insert into public.moderation_actions (university_id, report_id, moderator_id, action)
  values (p_university, p_report, caller, case when p_closed then 'close' else 'reopen' end);
end;
$$;

revoke all on all functions in schema private from public, anon, authenticated, service_role;
grant execute on function private.is_active_student(uuid, uuid), private.can_view_profile(uuid, uuid)
  to authenticated;

grant select on public.student_memberships, public.profiles, public.profile_photos,
  public.interests, public.profile_interests, public.matching_preferences, public.cycle_opt_ins,
  public.blocks, public.reports, public.moderation_actions to authenticated;
grant select (university_id, id, mode, week_of, opens_at, closes_at, reveals_at, accept_until, access_until)
  on public.matching_cycles to authenticated;

create policy membership_owner on public.student_memberships for select to authenticated
  using (user_id = (select auth.uid()));
create policy visible_profiles on public.profiles for select to authenticated
  using (private.can_view_profile(university_id, user_id));
create policy visible_photos on public.profile_photos for select to authenticated
  using (private.can_view_profile(university_id, user_id));
create policy interest_catalog on public.interests for select to authenticated using (true);
create policy visible_interests on public.profile_interests for select to authenticated
  using (private.can_view_profile(university_id, user_id));
create policy private_preferences on public.matching_preferences for select to authenticated
  using (user_id = (select auth.uid()) and private.is_active_student(university_id, user_id));
create policy campus_cycles on public.matching_cycles for select to authenticated
  using (private.is_active_student(university_id, (select auth.uid())));
create policy own_opt_ins on public.cycle_opt_ins for select to authenticated
  using (user_id = (select auth.uid()) and private.is_active_student(university_id, user_id));
create policy outgoing_blocks on public.blocks for select to authenticated
  using (blocker_id = (select auth.uid()) and private.is_active_student(university_id, blocker_id));
-- Staff assignments are looked up by a definer so they need no client table grant.
create function private.is_moderator(p_university uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select from public.university_moderators
    where (university_id, user_id) = (p_university, auth.uid())
  );
$$;
revoke all on function private.is_moderator(uuid) from public, anon, authenticated, service_role;
grant execute on function private.is_moderator(uuid) to authenticated;
create policy campus_reports on public.reports for select to authenticated
  using (private.is_moderator(university_id));
create policy campus_moderation_history on public.moderation_actions for select to authenticated
  using (private.is_moderator(university_id));

grant select on public.universities, public.university_email_domains, public.university_report_reasons,
  public.university_contact_channels, public.student_memberships,
  public.interests, public.profile_interests, public.matching_preferences, public.matching_cycles,
  public.cycle_opt_ins, public.blocks, public.university_moderators to service_role;
grant insert (id, slug, time_zone, max_bio_length, max_profile_photos, max_profile_interests),
  update (slug, time_zone, max_bio_length, max_profile_photos, max_profile_interests)
  on public.universities to service_role;
grant insert, delete on public.university_email_domains, public.university_report_reasons,
  public.university_contact_channels to service_role;
grant insert, update on public.interests to service_role;
grant insert (university_id, id, mode, week_of, opens_at, closes_at, reveals_at, accept_until, access_until,
  max_matches_per_student)
  on public.matching_cycles to service_role;

-- These are the only public RPCs introduced here. Revoke defaults individually
-- so unrelated functions in the Supabase public schema keep their existing grants.
revoke all on function
  public.register_profile_photo(uuid, uuid, uuid, integer),
  public.get_photo_deletions(integer),
  public.complete_photo_deletion(uuid),
  public.set_cycle_opt_in(uuid, uuid, boolean),
  public.set_student_block(uuid, uuid, boolean),
  public.get_my_matches(uuid),
  public.respond_to_match(uuid, uuid, uuid, public.match_decision),
  public.save_profile(uuid, text, text, text, boolean, uuid[]),
  public.set_my_contact(uuid, text, text),
  public.get_my_contact(uuid),
  public.get_match_contact(uuid, uuid, uuid),
  public.remove_profile_photo(uuid, uuid),
  public.authorize_profile_photo(uuid, uuid),
  public.file_match_report(uuid, uuid, uuid, text),
  public.get_my_reports(uuid),
  public.set_report_closed(uuid, uuid, boolean)
from public, anon, authenticated, service_role;

grant execute on function
  public.set_student_membership(uuid, uuid, public.membership_state),
  public.set_university_moderator(uuid, uuid, boolean),
  public.publish_matches(uuid, uuid, jsonb),
  public.prepare_account_deletion(uuid, text),
  public.purge_matching_cycle(uuid, uuid),
  public.purge_closed_reports(uuid, timestamptz),
  public.register_profile_photo(uuid, uuid, uuid, integer),
  public.get_photo_deletions(integer),
  public.complete_photo_deletion(uuid)
to service_role;

grant execute on function
  public.set_cycle_opt_in(uuid, uuid, boolean),
  public.set_student_block(uuid, uuid, boolean),
  public.get_my_matches(uuid),
  public.respond_to_match(uuid, uuid, uuid, public.match_decision),
  public.save_profile(uuid, text, text, text, boolean, uuid[]),
  public.set_my_contact(uuid, text, text),
  public.get_my_contact(uuid),
  public.get_match_contact(uuid, uuid, uuid),
  public.remove_profile_photo(uuid, uuid),
  public.authorize_profile_photo(uuid, uuid),
  public.file_match_report(uuid, uuid, uuid, text),
  public.get_my_reports(uuid),
  public.set_report_closed(uuid, uuid, boolean)
to authenticated;
