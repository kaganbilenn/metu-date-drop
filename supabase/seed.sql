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

-- These catalog labels, ordering, and limits are provisional local fixtures.
update public.universities u set min_profile_photos = 1, max_profile_photos = 4,
  min_profile_interests = 3, max_profile_interests = 10, max_bio_length = 300
where slug = 'metu' and not exists (
  select from private.onboarding_configs c where c.university_id = u.id
);

with choices(slug, label, position) as (
  values ('walking','Yürüyüş',1), ('music','Müzik',2), ('books','Kitaplar',3),
    ('cinema','Sinema',4), ('sports','Spor',5), ('photography','Fotoğrafçılık',6),
    ('cooking','Yemek yapmak',7), ('board-games','Masa oyunları',8),
    ('art','Sanat',9), ('nature','Doğa',10)
), interest_ids as (
  insert into public.interests (slug) select slug from choices
  on conflict (slug) do update set slug = excluded.slug returning id, slug
), catalog as (
  select jsonb_agg(jsonb_build_object('id', i.id::text, 'label', c.label) order by c.position) as options
  from choices c join interest_ids i using (slug)
)
insert into private.onboarding_configs (university_id, version, active, steps)
select u.id, 1, true,
  '[
    {"id":"identity","title":"Kendini tanıt","questions":[
      {"id":"display_name","label":"Görünen ad","type":"text","required":true,"max":60},
      {"id":"department","label":"Bölüm","type":"text","required":true,"max":100},
      {"id":"academic_year","label":"Sınıf","type":"select","required":true,"options":[
        {"id":"prep","label":"Hazırlık"},{"id":"year_1","label":"1. sınıf"},
        {"id":"year_2","label":"2. sınıf"},{"id":"year_3","label":"3. sınıf"},
        {"id":"year_4","label":"4. sınıf"},{"id":"other","label":"Diğer"}
      ]}
    ]},
    {"id":"photos","title":"Fotoğraflar","questions":[
      {"id":"photos","label":"Profil fotoğrafları","type":"photos","required":true}
    ]}
  ]'::jsonb ||
  jsonb_build_array(jsonb_build_object('id','interests','title','İlgi alanların',
    'questions',jsonb_build_array(jsonb_build_object('id','interests','label','İlgi alanları',
      'type','multi_select','required',true,'max',100,'options',catalog.options)))) ||
  '[{"id":"about","title":"Biraz daha","questions":[
    {"id":"bio","label":"Hakkında","type":"textarea","max":3000}
  ]}]'::jsonb
from public.universities u cross join catalog
where u.slug = 'metu' and not exists (select from private.onboarding_configs c where c.university_id = u.id)
on conflict (university_id, version) do nothing;

-- Local demo cycles only. Seed once per study week and never overwrite an existing schedule.
insert into public.matching_cycles (university_id, mode, week_of, opens_at, closes_at, reveals_at,
  accept_until, access_until, max_matches_per_student, is_test, participation_requirements)
select u.id, demo.mode::public.drop_mode, date_trunc('week', now() at time zone u.time_zone)::date,
  now() + demo.opens, now() + demo.closes, now() + demo.reveals,
  now() + demo.reveals + interval '1 day', now() + demo.reveals + interval '2 days', 1, true, '{}'::text[]
from public.universities u cross join (values
  ('date', interval '-1 hour', interval '1 day', interval '2 days'),
  ('friend', interval '1 day', interval '2 days', interval '3 days')
) demo(mode, opens, closes, reveals)
where u.slug = 'metu'
on conflict (university_id, mode, week_of) do nothing;
