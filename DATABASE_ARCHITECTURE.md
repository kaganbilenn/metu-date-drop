# Phase 2 Database Architecture

Date Drop and Friend Drop use separate weekly pools per university. The migrations establish the schema, access rules, and transactional RPCs. A trusted matching job supplies candidate pairs. Each cycle configures its result limit and deadlines.

## Tables and constraints

| Tables | Relationships and constraints |
| --- | --- |
| `universities`, `university_email_domains`, `university_report_reasons`, `university_contact_channels` | Each university configures its time zone, profile limits, approved email domains, report categories, and contact channels. |
| `student_memberships`, `private.student_enrollment_rules` | Memberships use `(university_id, user_id)` with a foreign key to `auth.users`. The Auth signup hook enforces exact-domain enrollment rules and local-part patterns. First email confirmation provisions an eligible membership in the same transaction. Repeat login preserves existing membership state. The trusted membership RPC remains available for administration. |
| `profiles`, `profile_photos`, `interests`, `profile_interests`, `matching_preferences` | One profile per membership. Photo positions and interest links are unique per profile. Unpublished photos and draft order are owner-only. Matching preferences remain separate from profile and onboarding data. |
| `private.onboarding_configs`, `private.onboarding_drafts`, `private.profile_photo_uploads` | Immutable configuration versions, membership-scoped drafts, and expiring upload reservations. Membership deletion cascades to drafts and detaches unfinished uploads for cleanup. |
| `matching_cycles`, `cycle_opt_ins` | One cycle per university, mode, and local `week_of` date. Opt-ins reference both cycle and membership using the university key. The cycle defines finite opening, closing, reveal, acceptance, and access timestamps, plus the maximum number of results per student. |
| `matches`, `match_members` | A sorted pair is unique within a cycle. Both students reference opt-ins in that university and cycle. A deferred constraint requires exactly two member rows for the pair. Each member owns a single pending, accepted, or declined decision. |
| `blocks`, `reports`, `university_moderators`, `moderation_actions` | Directed, unique same-campus blocks. Reports link to a revealed match and use approved reason codes. Staff access comes from campus assignments. Closing or reopening a case records an audit action in the same transaction. |
| `private.contact_details`, `private.account_lifecycle`, `private.photo_deletions` | Optional contact data, account deletion state, and a retryable photo deletion queue. These tables are outside the Data API. The sign-in email stays in Supabase Auth. |

Composite foreign keys prevent cross-university references, and pair uniqueness prevents reversed or repeated pairs in the same cycle. Additional indexes cover member history, incoming blocks, opt-ins by student, and moderation lookup by case or status. [PostgreSQL constraints](https://www.postgresql.org/docs/current/ddl-constraints.html)

## Publication and access

Eligibility-changing writes serialize on a university row. Publication, opt-ins, blocks, suspension, and decisions recheck state and time after acquiring that lock. Account changes take the Auth account lock first and acquire affected university locks in UUID order. The account and university version writes make stale transactions at stricter isolation fail with a serialization error. Retry the whole transaction in that case.

## Weekly Drop settings

Schedule each campus and mode in `public.matching_cycles` using UTC timestamps and its local `week_of`. The dashboard formats times using `public.universities.time_zone`. It displays the latest started cycle that has not expired, or the next upcoming cycle when none has started. An unpublished cycle is closed between the participation cutoff and the scheduled reveal. Results are revealed only when both `published_at` and the scheduled reveal allow it.

The current RPC allows new joins only on explicitly labeled test cycles with an empty `participation_requirements` list. Missing requirements, unimplemented identifiers, and every non-test cycle deny new joins. A known participant can still withdraw inside the open window when eligibility is closed. Profile completeness is displayed separately. Future reviewed questionnaire requirements can use stable identifiers in the cycle list once their server-side checks are implemented. The migration enables no production participation.

`get_my_weekly_drops` returns each mode’s state, deadline, and database time. The countdown refreshes the server snapshot at boundaries. `set_cycle_opt_in` rechecks membership, eligibility, and the inclusive-open, exclusive-close window after locking. Repeated requests to set the same participation state do not create new records. The local seed creates labeled demo cycles for METU without changing existing schedules or publishing results.

The publisher checks the cycle limit, opt-in state, active memberships, and blocks in both directions. If any pair is ineligible, the entire batch rolls back. A successful publication commits the results and its marker together. An identical retry, including a reordering of pairs or students, returns the original timestamp. A changed batch is rejected. If a block or suspension wins the lock first, the publisher sees it. If publication wins first, the later operation invalidates the affected results.

At reveal, each participant can see their result and the counterpart's visible profile. A decline removes result-based access for both participants. A pending result expires at `accept_until`. A mutually accepted result stays accessible until `access_until`. Both endpoints are exclusive. Blocking, suspension, and revocation invalidate old results permanently. A separate eligible match can independently authorize profile access. The contact RPC returns the counterpart's current shared contact value only when both participants accepted the **same** match and that match still grants access.

Exposed tables use default-deny RLS and explicit grants. Memberships, opt-ins, preferences, and outgoing blocks have owner-scoped reads. Profile and photo metadata policies use an authorization helper owned by the migration role, which reads the base tables without recursing into profile RLS. Moderators can read cases and audit entries for assigned campuses. Privileged RPCs derive student identity from `auth.uid()`, fix `search_path`, and restrict execution to the appropriate role. Keep RLS-bypassing keys on the server. [Supabase RLS](https://supabase.com/docs/guides/database/postgres/row-level-security)

The private photo bucket denies direct client Storage access, including signed URL creation. The upload route requires a same-origin authenticated request and reserves capacity under the university lock. It limits the request to 3 MiB and accepts actual static JPEG, PNG, or WebP input within 6,000 pixels per side and 16 megapixels. It stores only re-encoded JPEGs of at most 1,600 pixels per side under new UUID keys. Draft uploads and order changes reach authorized counterparts only on publication. Deletion revokes access immediately. Each download checks `authorize_profile_photo` with the viewer's JWT from an SSR cookie or bearer header, then streams uncached bytes. A signed URL previously minted through privileged access can outlive revocation. Remove the old object or revoke the Storage signing key and purge cached responses to invalidate those links. [Supabase Storage access control](https://supabase.com/docs/guides/storage/security/access-control) · [Storage URL signing keys](https://supabase.com/docs/guides/storage/security/signing-keys)

## Onboarding settings

Use a trusted SQL connection to insert a new version in `private.onboarding_configs`, then switch the old and new `active` values in one transaction. A university-specific active version overrides the optional default with `university_id IS NULL`. Use the `supabase/seed.sql` definition as a starting point. Array order controls steps, questions, and options. Keep IDs stable when relabeling or reordering. Use `enabled: false` to retire an item in the new version. A step's `when` references an enabled choice in an earlier unconditional single-select question. The database validates each version. Supported input types are text, textarea, single-select, multi-select, and the reserved photo step.

Set min/max photo and interest counts and maximum bio length in `public.universities`. The local pilot uses 1–4 photos, 3–10 interests, and a 300-character optional bio. Interest catalog choices reference IDs from `public.interests`. University-specific options live in the versioned configuration. The pilot uses a free-text department field and provisional academic year and interest options. A reviewed department catalog can replace the field with a single-select version. Existing answers stay private with their stable values and the labels recorded on save. Removed or disabled items remain in the draft and are excluded from new publication. Stale form versions and revisions are rejected. Only the fixed profile fields and eligible photos are published. Profile completeness is calculated in PostgreSQL and does not grant matching eligibility.

## Deletion and retention

The server calls `prepare_account_deletion` before the Auth Admin API deletes the account. Preparation removes campus memberships, matching data, contact values, and profile metadata, queues photo deletion, and prevents reactivation during retries. It requires an explicit disposition for related moderation data. `erase` removes related cases and actions. `retain_redacted` clears the deleted user's references and removes the match reference while preserving the categorical case record. The publication marker survives participant deletion to prevent republishing.

Run `node --env-file=.env.local scripts/cleanup-profile-photos.mjs` with the server key to process a bounded batch. The job reconciles expired upload reservations and old unreferenced objects, deletes through Storage, and acknowledges after the object is gone. Retries are safe. No cleanup schedule is installed. Operators can purge an expired cycle's participant data or closed moderation cases using explicit cutoffs. No retention schedule is seeded.

## Local verification

On a disposable local Supabase stack, apply the migrations with `supabase start` or `supabase db reset --local`. Run the SQL files with `psql -v ON_ERROR_STOP=1` using the local administrative database connection. `01_access_and_integrity.sql` rolls back its test data. `02_concurrency.sql` commits fixtures so two `dblink` sessions can see them, then cleans them up. Set the session variable `app.test_dblink_conninfo` to the same disposable local server's connection parameters with permission to switch to the test roles. The script adds the current database name to that connection string.

For the HTTP suite, copy `.env.example` to `.env.local` and fill in the local keys. Run `npm run build` and `npm run start -- --hostname 127.0.0.1 --port 3210`, then run `node --env-file=.env.local supabase/integration/auth-storage.mjs`. The suite uses disposable users and leaves its isolated university and cycle fixtures in the local database.

## Decisions for review

- Approved campus domains, additional eligibility rules, re-verification cadence, age requirements, and whether one account may hold several active campus memberships.
- Profile fields to reveal, profile limits, weekly timing and pool thresholds, criteria and weights, and handling of repeated pairings across weeks.
- Contact channels and access duration, moderator workflow, and KVKK retention or deletion requirements. Set the per-cycle windows and limits and the per-campus catalogs before enabling participation.
