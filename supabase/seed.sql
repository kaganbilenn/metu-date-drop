-- Disposable local pilot settings. Migrations leave production enrollment closed.
insert into public.universities
  (slug, time_zone, max_bio_length, max_profile_photos, max_profile_interests)
values ('metu', 'Europe/Istanbul', 250, 3, 5)
on conflict (slug) do nothing;

insert into public.university_email_domains (university_id, domain)
select id, 'metu.edu.tr' from public.universities where slug = 'metu'
on conflict do nothing;

insert into private.student_enrollment_rules (domain, university_id, local_part_pattern, enabled)
select 'metu.edu.tr', id, 'e[0-9]{6}', true from public.universities where slug = 'metu'
on conflict (domain) do nothing;
