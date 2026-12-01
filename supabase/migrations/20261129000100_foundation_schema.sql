create schema private;
revoke all on schema private from public, anon, authenticated, service_role;

create type public.drop_mode as enum ('date', 'friend');
create type public.membership_state as enum ('active', 'suspended', 'revoked');
create type public.match_decision as enum ('pending', 'accepted', 'declined');

create table public.universities (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  time_zone text not null check (time_zone <> ''),
  max_bio_length integer not null check (max_bio_length >= 0),
  max_profile_photos integer not null check (max_profile_photos >= 0),
  max_profile_interests integer not null check (max_profile_interests >= 0),
  write_version bigint not null default 0
);

create table public.university_email_domains (
  university_id uuid not null references public.universities,
  domain text not null check (domain = lower(btrim(domain)) and domain <> '' and domain not like '%@%'),
  primary key (university_id, domain)
);

create table public.university_report_reasons (
  university_id uuid not null references public.universities,
  code text not null check (code ~ '^[a-z][a-z0-9_]{0,63}$'),
  primary key (university_id, code)
);

create table public.university_contact_channels (
  university_id uuid not null references public.universities,
  code text not null check (code ~ '^[a-z][a-z0-9_]{0,63}$'),
  primary key (university_id, code)
);

create table public.student_memberships (
  university_id uuid not null references public.universities,
  user_id uuid not null references auth.users,
  state public.membership_state not null,
  verified_at timestamptz not null,
  primary key (university_id, user_id)
);
create index student_memberships_user_idx on public.student_memberships (user_id, university_id);

create table public.profiles (
  university_id uuid not null,
  user_id uuid not null,
  display_name text not null check (btrim(display_name) <> ''),
  department text,
  bio text,
  is_visible boolean not null,
  primary key (university_id, user_id),
  foreign key (university_id, user_id) references public.student_memberships on delete cascade
);

create table public.profile_photos (
  object_key uuid primary key,
  university_id uuid not null,
  user_id uuid not null,
  position integer not null check (position >= 0),
  unique (university_id, user_id, position),
  foreign key (university_id, user_id) references public.profiles on delete cascade
);

create table public.interests (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique
);

create table public.profile_interests (
  university_id uuid not null,
  user_id uuid not null,
  interest_id uuid not null references public.interests,
  primary key (university_id, user_id, interest_id),
  foreign key (university_id, user_id) references public.profiles on delete cascade
);

create table public.matching_preferences (
  university_id uuid not null,
  user_id uuid not null,
  mode public.drop_mode not null,
  primary key (university_id, user_id, mode),
  foreign key (university_id, user_id) references public.student_memberships on delete cascade
);

create table public.matching_cycles (
  university_id uuid not null references public.universities,
  id uuid not null default gen_random_uuid(),
  mode public.drop_mode not null,
  week_of date not null,
  opens_at timestamptz not null,
  closes_at timestamptz not null,
  reveals_at timestamptz not null,
  accept_until timestamptz not null,
  access_until timestamptz not null,
  max_matches_per_student integer not null check (max_matches_per_student > 0),
  published_at timestamptz,
  publication_digest bytea,
  primary key (university_id, id),
  unique (university_id, mode, week_of),
  check (isfinite(week_of) and isfinite(opens_at) and isfinite(closes_at) and isfinite(reveals_at)
    and isfinite(accept_until) and isfinite(access_until)),
  check (opens_at < closes_at and closes_at <= reveals_at
    and reveals_at < accept_until and accept_until <= access_until),
  check (publication_digest is null or published_at is not null)
);

create table public.cycle_opt_ins (
  university_id uuid not null,
  cycle_id uuid not null,
  user_id uuid not null,
  is_active boolean not null,
  primary key (university_id, cycle_id, user_id),
  foreign key (university_id, cycle_id) references public.matching_cycles on delete cascade,
  foreign key (university_id, user_id) references public.student_memberships on delete cascade
);
create index cycle_opt_ins_user_idx on public.cycle_opt_ins (university_id, user_id);

create table public.matches (
  university_id uuid not null,
  cycle_id uuid not null,
  id uuid not null default gen_random_uuid(),
  student_a uuid not null,
  student_b uuid not null,
  invalidated_at timestamptz,
  primary key (university_id, cycle_id, id),
  unique (university_id, cycle_id, student_a, student_b),
  foreign key (university_id, cycle_id) references public.matching_cycles on delete cascade,
  foreign key (university_id, cycle_id, student_a) references public.cycle_opt_ins,
  foreign key (university_id, cycle_id, student_b) references public.cycle_opt_ins,
  check (student_a < student_b)
);

create table public.match_members (
  university_id uuid not null,
  cycle_id uuid not null,
  match_id uuid not null,
  user_id uuid not null,
  decision public.match_decision not null default 'pending',
  responded_at timestamptz,
  primary key (university_id, cycle_id, match_id, user_id),
  foreign key (university_id, cycle_id, match_id) references public.matches on delete cascade,
  foreign key (university_id, cycle_id, user_id) references public.cycle_opt_ins,
  check ((decision = 'pending') = (responded_at is null))
);
create index match_members_user_idx on public.match_members (university_id, user_id, cycle_id);

create table public.blocks (
  university_id uuid not null,
  blocker_id uuid not null,
  blocked_id uuid not null,
  primary key (university_id, blocker_id, blocked_id),
  foreign key (university_id, blocker_id) references public.student_memberships on delete cascade,
  foreign key (university_id, blocked_id) references public.student_memberships on delete cascade,
  check (blocker_id <> blocked_id)
);
create index blocks_blocked_idx on public.blocks (university_id, blocked_id, blocker_id);

create table public.reports (
  university_id uuid not null references public.universities,
  id uuid not null default gen_random_uuid(),
  cycle_id uuid,
  match_id uuid,
  reporter_id uuid,
  subject_id uuid,
  reason_code text not null,
  status text not null default 'open' check (status in ('open', 'closed')),
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  primary key (university_id, id),
  unique (university_id, cycle_id, match_id, reporter_id),
  foreign key (university_id, reason_code) references public.university_report_reasons,
  foreign key (university_id, cycle_id, match_id) references public.matches on delete set null (cycle_id, match_id),
  foreign key (university_id, reporter_id) references public.student_memberships on delete set null (reporter_id),
  foreign key (university_id, subject_id) references public.student_memberships on delete set null (subject_id),
  check (reporter_id <> subject_id),
  check ((status = 'closed') = (closed_at is not null))
);
create index reports_queue_idx on public.reports (university_id, status, created_at);
create index reports_reporter_idx on public.reports (university_id, reporter_id);
create index reports_subject_idx on public.reports (university_id, subject_id);

create table public.university_moderators (
  university_id uuid not null references public.universities,
  user_id uuid not null references auth.users,
  primary key (university_id, user_id)
);

create table public.moderation_actions (
  university_id uuid not null,
  id uuid not null default gen_random_uuid(),
  report_id uuid not null,
  moderator_id uuid,
  action text not null check (action in ('close', 'reopen')),
  created_at timestamptz not null default now(),
  primary key (university_id, id),
  foreign key (university_id, report_id) references public.reports on delete cascade,
  foreign key (university_id, moderator_id) references public.university_moderators on delete set null (moderator_id)
);
create index moderation_actions_case_idx on public.moderation_actions (university_id, report_id, created_at);
create index moderation_actions_actor_idx on public.moderation_actions (university_id, moderator_id);

create table private.contact_details (
  university_id uuid not null,
  user_id uuid not null,
  channel text not null,
  contact_value text not null check (btrim(contact_value) <> ''),
  primary key (university_id, user_id),
  foreign key (university_id, channel) references public.university_contact_channels,
  foreign key (university_id, user_id) references public.student_memberships on delete cascade
);

create table private.account_lifecycle (
  user_id uuid primary key references auth.users on delete cascade,
  deletion_disposition text check (deletion_disposition in ('erase', 'retain_redacted'))
);

create table private.photo_deletions (
  object_key uuid primary key,
  queued_at timestamptz not null default now()
);

-- Check each affected match after a transaction has assembled or removed its members.
create function private.require_two_match_members()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  tenant uuid := coalesce(new.university_id, old.university_id);
  cycle uuid := coalesce(new.cycle_id, old.cycle_id);
  match uuid;
begin
  if tg_table_name = 'matches' then
    match := new.id;
  else
    match := coalesce(new.match_id, old.match_id);
  end if;

  if exists (
    select from public.matches m
    left join public.match_members mm on (mm.university_id, mm.cycle_id, mm.match_id) =
      (m.university_id, m.cycle_id, m.id)
    where (m.university_id, m.cycle_id, m.id) = (tenant, cycle, match)
    group by m.student_a, m.student_b
    having count(mm.user_id) <> 2 or not bool_and(mm.user_id in (m.student_a, m.student_b))
  ) then
    raise exception 'A match must have exactly two members' using errcode = '23514';
  end if;
  return null;
end;
$$;

create constraint trigger match_requires_members after insert or update on public.matches
  deferrable initially deferred for each row execute function private.require_two_match_members();
create constraint trigger member_preserves_match_size after insert or delete on public.match_members
  deferrable initially deferred for each row execute function private.require_two_match_members();

create function private.prevent_match_member_move()
returns trigger language plpgsql set search_path = '' as $$
begin
  if (new.university_id, new.cycle_id, new.match_id, new.user_id)
     is distinct from (old.university_id, old.cycle_id, old.match_id, old.user_id) then
    raise exception 'Match member keys are immutable' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger keep_match_member_keys before update on public.match_members
  for each row execute function private.prevent_match_member_move();

create function private.queue_removed_photo()
returns trigger language plpgsql set search_path = '' as $$
begin
  insert into private.photo_deletions (object_key) values (old.object_key) on conflict do nothing;
  return null;
end;
$$;

create trigger enqueue_photo_deletion after delete on public.profile_photos
  for each row execute function private.queue_removed_photo();

-- Explicit grants also remove Supabase's project-level default public grants.
do $$
declare relation regclass;
begin
  foreach relation in array array[
    'public.universities', 'public.university_email_domains', 'public.university_report_reasons',
    'public.university_contact_channels', 'public.student_memberships',
    'public.profiles', 'public.profile_photos', 'public.interests', 'public.profile_interests',
    'public.matching_preferences', 'public.matching_cycles', 'public.cycle_opt_ins',
    'public.matches', 'public.match_members', 'public.blocks', 'public.reports',
    'public.university_moderators', 'public.moderation_actions'
  ]::regclass[]
  loop
    execute format('alter table %s enable row level security', relation);
    execute format('revoke all on %s from public, anon, authenticated, service_role', relation);
  end loop;
end;
$$;

revoke all on all functions in schema private from public, anon, authenticated, service_role;
revoke all on all tables in schema private from public, anon, authenticated, service_role;
