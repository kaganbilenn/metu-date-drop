create table private.profile_photo_uploads (
  object_key uuid primary key default gen_random_uuid(),
  university_id uuid not null,
  user_id uuid,
  expires_at timestamptz not null default (clock_timestamp() + interval '15 minutes'),
  foreign key (university_id, user_id) references public.student_memberships on delete set null (user_id)
);
create index profile_photo_uploads_owner_idx on private.profile_photo_uploads (university_id, user_id);
create index profile_photo_uploads_expiry_idx on private.profile_photo_uploads (expires_at);

alter table private.profile_photo_uploads enable row level security;
revoke all on private.profile_photo_uploads from public, anon, authenticated, service_role;

-- The app uploads only sanitized JPEGs. Keep support for previously stored image types.
update storage.buckets set file_size_limit = 3145728,
  allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp', 'image/avif', 'image/gif']
where id = 'profile-photos';

drop policy visible_photos on public.profile_photos;
create policy visible_photos on public.profile_photos for select to authenticated
  using ((user_id = (select auth.uid()) or is_published) and private.can_view_profile(university_id, user_id));
revoke select on public.profile_photos from authenticated;
grant select (object_key, university_id, user_id, position) on public.profile_photos to authenticated;

create or replace function public.authorize_profile_photo(p_university uuid, p_object_key uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select from public.profile_photos p
    where (p.university_id, p.object_key) = (p_university, p_object_key)
      and (p.user_id = auth.uid() or p.is_published)
      and private.can_view_profile(p_university, p.user_id)
  );
$$;

create function public.reserve_profile_photo(p_university uuid, p_user uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  answer uuid;
  maximum integer;
  cfg private.onboarding_configs;
begin
  perform private.require_active_student(p_university, p_user);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, p_user);
  cfg := private.current_onboarding(p_university);
  if cfg.id is null or not exists (
    select from jsonb_array_elements(cfg.steps) s
    cross join lateral jsonb_array_elements(s->'questions') q
    where q->>'type' = 'photos' and coalesce((q->>'enabled')::boolean, true)
      and private.onboarding_step_visible(s, private.onboarding_answers(p_university, p_user))
  ) then
    raise exception 'Photo step unavailable' using errcode = '42501';
  end if;

  maximum := (private.onboarding_limits(p_university)->>'max_photos')::integer;
  if (select count(*) from public.profile_photos where (university_id, user_id) = (p_university, p_user))
    + (select count(*) from private.profile_photo_uploads
      where (university_id, user_id) = (p_university, p_user) and expires_at > clock_timestamp()) >= maximum then
    raise exception 'Photo limit reached' using errcode = '23514';
  end if;
  insert into private.profile_photo_uploads (university_id, user_id)
  values (p_university, p_user) returning object_key into answer;
  return answer;
end;
$$;

create function public.finish_profile_photo(p_university uuid, p_user uuid, p_object_key uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  next_position integer;
  next_draft_position integer;
  maximum integer;
begin
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, p_user);

  if exists (select from public.profile_photos
    where (university_id, user_id, object_key) = (p_university, p_user, p_object_key)) then
    return;
  end if;
  perform from private.profile_photo_uploads
  where (university_id, user_id, object_key) = (p_university, p_user, p_object_key)
    and expires_at > clock_timestamp() for update;
  if not found or not exists (
    select from storage.objects where bucket_id = 'profile-photos' and name = p_object_key::text
      and metadata->>'mimetype' = 'image/jpeg'
  ) then
    raise exception 'Photo upload unavailable' using errcode = '55000';
  end if;

  maximum := (private.onboarding_limits(p_university)->>'max_photos')::integer;
  if (select count(*) from public.profile_photos where (university_id, user_id) = (p_university, p_user)) >= maximum then
    raise exception 'Photo limit reached' using errcode = '23514';
  end if;
  insert into public.profiles (university_id, user_id, is_visible)
  values (p_university, p_user, false) on conflict (university_id, user_id) do nothing;

  select coalesce(max(position), -1) + 1, coalesce(max(coalesce(draft_position, position)), -1) + 1
  into next_position, next_draft_position from public.profile_photos
  where (university_id, user_id) = (p_university, p_user);

  insert into public.profile_photos (object_key, university_id, user_id, position, is_published, draft_position)
  values (p_object_key, p_university, p_user, next_position, false, next_draft_position);
  delete from private.profile_photo_uploads where object_key = p_object_key;
end;
$$;

create function public.cancel_profile_photo(p_university uuid, p_user uuid, p_object_key uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.lock_university(p_university);
  -- Release the quota immediately. Keep the lease for cleanup of an ambiguous upload.
  update private.profile_photo_uploads set user_id = null
  where (university_id, user_id, object_key) = (p_university, p_user, p_object_key);
end;
$$;

create function public.reorder_my_profile_photos(p_university uuid, p_objects uuid[])
returns void language plpgsql security definer set search_path = '' as $$
declare caller uuid := auth.uid();
begin
  perform private.require_active_student(p_university, caller);
  perform private.lock_university(p_university);
  perform private.require_active_student(p_university, caller);

  if p_objects is null or cardinality(p_objects) > 24 or cardinality(p_objects) <> (
    select count(*) from public.profile_photos where (university_id, user_id) = (p_university, caller)
  ) or cardinality(p_objects) <> (
    select count(*) from public.profile_photos
    where (university_id, user_id) = (p_university, caller) and object_key = any(p_objects)
  ) then
    raise exception 'Photo order must include each owned photo once' using errcode = '22023';
  end if;
  update public.profile_photos p set draft_position = o.position - 1
  from unnest(p_objects) with ordinality o(object_key, position)
  where (p.university_id, p.user_id, p.object_key) = (p_university, caller, o.object_key);
end;
$$;

create function public.claim_profile_photo_cleanup(p_limit integer)
returns table (object_key uuid) language plpgsql security definer set search_path = '' as $$
declare batch integer := least(greatest(p_limit, 0), 100);
begin
  with expired as (
    select u.object_key from private.profile_photo_uploads u where u.expires_at <= clock_timestamp()
    order by u.expires_at limit batch for update skip locked
  ), removed as (
    delete from private.profile_photo_uploads u using expired e
    where u.object_key = e.object_key returning u.object_key
  )
  insert into private.photo_deletions (object_key) select r.object_key from removed r
  on conflict on constraint photo_deletions_pkey do nothing;

  -- Reconcile any late or interrupted Storage writes after a grace period.
  insert into private.photo_deletions (object_key)
  select (case when o.name ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then o.name::uuid end)
  from storage.objects o
  where o.bucket_id = 'profile-photos' and o.created_at < clock_timestamp() - interval '1 hour'
    and o.name ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    and not exists (select from public.profile_photos p where p.object_key::text = o.name)
    and not exists (select from private.profile_photo_uploads u where u.object_key::text = o.name)
    and not exists (select from private.photo_deletions d where d.object_key::text = o.name)
  order by o.created_at limit batch on conflict on constraint photo_deletions_pkey do nothing;

  return query select d.object_key from private.photo_deletions d
  order by d.queued_at, d.object_key limit batch;
end;
$$;

revoke all on function public.reserve_profile_photo(uuid,uuid), public.finish_profile_photo(uuid,uuid,uuid),
  public.cancel_profile_photo(uuid,uuid,uuid), public.reorder_my_profile_photos(uuid,uuid[]),
  public.claim_profile_photo_cleanup(integer) from public, anon, authenticated, service_role;
grant execute on function public.reserve_profile_photo(uuid,uuid), public.finish_profile_photo(uuid,uuid,uuid),
  public.cancel_profile_photo(uuid,uuid,uuid), public.claim_profile_photo_cleanup(integer) to service_role;
grant execute on function public.reorder_my_profile_photos(uuid,uuid[]) to authenticated;
