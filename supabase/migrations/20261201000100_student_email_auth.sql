-- Enrollment opens only when an operator explicitly enables an exact-domain rule.
create table private.student_enrollment_rules (
  domain text primary key,
  university_id uuid not null,
  local_part_pattern text not null check (local_part_pattern <> ''),
  enabled boolean not null default false,
  foreign key (university_id, domain) references public.university_email_domains on delete cascade
);

alter table private.student_enrollment_rules enable row level security;
revoke all on private.student_enrollment_rules from public, anon, authenticated, service_role;

create function private.matches_student_email(p_email text, p_domain text, p_pattern text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(
    length(p_email) <= 254
    and p_email ~ '^[^@[:space:]]+@[^@[:space:]]+$'
    and lower(split_part(p_email, '@', 2)) = p_domain
    and lower(split_part(p_email, '@', 1)) ~ ('^(?:' || p_pattern || ')$'),
    false
  );
$$;

create function public.check_student_signup(event jsonb)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when exists (
    select from private.student_enrollment_rules r
    where r.domain = lower(split_part(event #>> '{user,email}', '@', 2))
      and r.enabled
      and private.matches_student_email(event #>> '{user,email}', r.domain, r.local_part_pattern)
      and coalesce(event #>> '{user,is_anonymous}', 'false') = 'false'
  ) then '{}'::jsonb
  else '{"error":{"http_code":403,"message":"Student enrollment unavailable for this address"}}'::jsonb
  end;
$$;

revoke all on function public.check_student_signup(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.check_student_signup(jsonb) to supabase_auth_admin;

create function private.guard_student_auth_credentials()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    -- The pilot has no self-serve email transfer or university change.
    if new.email is distinct from old.email or (
      nullif(new.email_change, '') is not null and new.email_change is distinct from old.email_change
    ) then
      raise exception 'Email changes are unavailable' using errcode = '42501';
    end if;
    if coalesce(new.encrypted_password, '') = ''
       or new.encrypted_password is not distinct from old.encrypted_password then
      return new;
    end if;
  end if;

  if exists (
    select from private.student_enrollment_rules r
    where r.domain = lower(split_part(new.email, '@', 2))
  ) then
    if tg_op = 'UPDATE' then
      raise exception 'Password setup is unavailable for student accounts' using errcode = '42501';
    end if;
    -- GoTrue may generate a temporary password internally when creating an OTP user.
    -- A caller-supplied password from the public signup endpoint is also discarded.
    new.encrypted_password := '';
  end if;
  return new;
end;
$$;

create trigger guard_student_auth_credentials
before insert or update of email, email_change, encrypted_password on auth.users
for each row execute function private.guard_student_auth_credentials();

create function private.provision_confirmed_student()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  target uuid;
  rule private.student_enrollment_rules%rowtype;
  email_domain text := lower(split_part(new.email, '@', 2));
begin
  if new.email_confirmed_at is null or new.is_anonymous then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.email_confirmed_at is not null then
    return new;
  end if;

  select university_id into target from private.student_enrollment_rules
  where domain = email_domain and enabled
    and private.matches_student_email(new.email, domain, local_part_pattern);
  if not found or private.lock_account_lifecycle(new.id) is not null then
    return new;
  end if;

  -- The Auth write holds the account row lock. Keep the same lock order as administration.
  perform private.lock_university(target);
  select * into rule from private.student_enrollment_rules
  where domain = email_domain and university_id = target for share;
  if not found or not rule.enabled
    or not private.matches_student_email(new.email, rule.domain, rule.local_part_pattern) then
    return new;
  end if;

  insert into public.student_memberships (university_id, user_id, state, verified_at)
  values (target, new.id, 'active', new.email_confirmed_at)
  on conflict (university_id, user_id) do nothing;
  return new;
end;
$$;

create trigger provision_confirmed_student
after insert or update of email_confirmed_at on auth.users
for each row execute function private.provision_confirmed_student();

revoke all on function private.matches_student_email(text, text, text),
  private.guard_student_auth_credentials(), private.provision_confirmed_student()
from public, anon, authenticated, service_role;
