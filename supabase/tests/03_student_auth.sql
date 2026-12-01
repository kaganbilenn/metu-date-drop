begin;

do $$
declare
  student uuid := gen_random_uuid();
  pending uuid := gen_random_uuid();
  campus uuid;
  baseline timestamptz;
begin
  select university_id into strict campus from private.student_enrollment_rules
  where domain = 'metu.edu.tr' and enabled;

  if public.check_student_signup('{"user":{"email":"E123456@METU.EDU.TR"}}') <> '{}'::jsonb
    or public.check_student_signup('{"user":{"email":"e123456@dept.metu.edu.tr"}}') -> 'error' is null
    or public.check_student_signup('{"user":{"email":"e123456@metu.edu.tr","is_anonymous":true}}') -> 'error' is null then
    raise exception 'Signup rules must match the full student address';
  end if;

  if has_function_privilege('authenticated', 'public.check_student_signup(jsonb)', 'EXECUTE')
    or has_function_privilege('anon', 'public.check_student_signup(jsonb)', 'EXECUTE') then
    raise exception 'The Auth hook must stay private';
  end if;

  insert into auth.users (id, email, encrypted_password)
    values (student, 'e987651@metu.edu.tr', 'synthetic password hash');
  if exists (select from public.student_memberships where user_id = student)
    or exists (select from auth.users where id = student and nullif(encrypted_password, '') is not null) then
    raise exception 'Unconfirmed users must have neither membership nor a stored password';
  end if;

  update auth.users set email_confirmed_at = now() where id = student;
  select verified_at into strict baseline from public.student_memberships
    where university_id = campus and user_id = student and state = 'active';
  if baseline is distinct from now() then
    raise exception 'First confirmation must provision the exact campus membership';
  end if;

  perform public.set_student_membership(campus, student, 'revoked');
  update auth.users set email_confirmed_at = null where id = student;
  update auth.users set email_confirmed_at = clock_timestamp() where id = student;
  if not exists (
    select from public.student_memberships
    where university_id = campus and user_id = student and state = 'revoked' and verified_at = baseline
  ) then
    raise exception 'Subsequent confirmation must preserve prior verification and revocation';
  end if;

  insert into auth.users (id, email) values (pending, 'e987652@metu.edu.tr');
  update private.student_enrollment_rules set enabled = false where domain = 'metu.edu.tr';
  if public.check_student_signup('{"user":{"email":"e123456@metu.edu.tr"}}') -> 'error' is null then
    raise exception 'A disabled enrollment rule must reject even a matching address';
  end if;
  update auth.users set email_confirmed_at = now() where id = pending;
  if exists (select from public.student_memberships where user_id = pending) then
    raise exception 'A closed enrollment must also reject pending provisioning';
  end if;
end;
$$;

rollback;
