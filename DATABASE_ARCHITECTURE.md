# Phase 2 Database Architecture

Date Drop and Friend Drop use separate weekly pools per university. The migrations establish the schema, access rules, and transactional RPCs. A trusted matching job supplies candidate pairs. Each cycle configures its result limit and deadlines.

## Tables and constraints

| Tables | Relationships and constraints |
| --- | --- |
| `universities`, `university_email_domains`, `university_report_reasons`, `university_contact_channels` | Each university configures its time zone, profile limits, approved email domains, report categories, and contact channels. |
| `student_memberships`, `private.student_enrollment_rules` | Memberships use `(university_id, user_id)` with a foreign key to `auth.users`. The Auth signup hook enforces exact-domain enrollment rules and local-part patterns. First email confirmation provisions an eligible membership in the same transaction. Repeat login preserves existing membership state. The trusted membership RPC remains available for administration. |
| `profiles`, `profile_photos`, `interests`, `profile_interests`, `matching_preferences` | One profile per membership. Photo positions and interest links are unique per profile. Preference rows are scoped to membership and mode. Add typed preference fields once matching criteria are agreed. |
| `matching_cycles`, `cycle_opt_ins` | One cycle per university, mode, and local `week_of` date. Opt-ins reference both cycle and membership using the university key. The cycle defines finite opening, closing, reveal, acceptance, and access timestamps, plus the maximum number of results per student. |
| `matches`, `match_members` | A sorted pair is unique within a cycle. Both students reference opt-ins in that university and cycle. A deferred constraint requires exactly two member rows for the pair. Each member owns a single pending, accepted, or declined decision. |
| `blocks`, `reports`, `university_moderators`, `moderation_actions` | Directed, unique same-campus blocks. Reports link to a revealed match and use approved reason codes. Staff access comes from campus assignments. Closing or reopening a case records an audit action in the same transaction. |
| `private.contact_details`, `private.account_lifecycle`, `private.photo_deletions` | Optional contact data, account deletion state, and a retryable photo deletion queue. These tables are outside the Data API. The sign-in email stays in Supabase Auth. |

Composite foreign keys prevent cross-university references, and pair uniqueness prevents reversed or repeated pairs in the same cycle. Additional indexes cover member history, incoming blocks, opt-ins by student, and moderation lookup by case or status. [PostgreSQL constraints](https://www.postgresql.org/docs/current/ddl-constraints.html)

## Publication and access

Eligibility-changing writes serialize on a university row. Publication, opt-ins, blocks, suspension, and decisions recheck state and time after acquiring that lock. Account changes take the Auth account lock first and acquire affected university locks in UUID order. The account and university version writes make stale transactions at stricter isolation fail with a serialization error. Retry the whole transaction in that case.

The publisher checks the cycle limit, opt-in state, active memberships, and blocks in both directions. If any pair is ineligible, the entire batch rolls back. A successful publication commits the results and its marker together. An identical retry, including a reordering of pairs or students, returns the original timestamp. A changed batch is rejected. If a block or suspension wins the lock first, the publisher sees it. If publication wins first, the later operation invalidates the affected results.

At reveal, each participant can see their result and the counterpart's visible profile. A decline removes result-based access for both participants. A pending result expires at `accept_until`. A mutually accepted result stays accessible until `access_until`. Both endpoints are exclusive. Blocking, suspension, and revocation invalidate old results permanently. A separate eligible match can independently authorize profile access. The contact RPC returns the counterpart's current shared contact value only when both participants accepted the **same** match and that match still grants access.

Exposed tables use default-deny RLS and explicit grants. Memberships, opt-ins, preferences, and outgoing blocks have owner-scoped reads. Profile and photo metadata policies use an authorization helper owned by the migration role, which reads the base tables without recursing into profile RLS. Moderators can read cases and audit entries for assigned campuses. Privileged RPCs derive student identity from `auth.uid()`, fix `search_path`, and restrict execution to the appropriate role. Keep RLS-bypassing keys on the server. [Supabase RLS](https://supabase.com/docs/guides/database/postgres/row-level-security)

The private photo bucket denies direct client Storage access, including signed URL creation. The server should upload a fresh random UUID key after validating the image and stripping metadata, then register it. If registration fails, remove the uploaded object and reconcile abandoned uploads after a configured grace period. Clients fetch `/api/profile-photos/{universityId}/{photoId}` with their bearer token. Each request checks `authorize_profile_photo` with the viewer's JWT, then streams the object with server credentials and `Cache-Control: private, no-store`. This endpoint issues no signed URLs. A signed URL previously minted through privileged access can outlive access revocation. Invalidate such links by removing the old object or revoking the Storage signing key and purging cached responses. [Supabase Storage access control](https://supabase.com/docs/guides/storage/security/access-control) · [Storage URL signing keys](https://supabase.com/docs/guides/storage/security/signing-keys)

## Deletion and retention

The server calls `prepare_account_deletion` before the Auth Admin API deletes the account. Preparation removes campus memberships, matching data, contact values, and profile metadata, queues photo deletion, and prevents reactivation during retries. It requires an explicit disposition for related moderation data. `erase` removes related cases and actions. `retain_redacted` clears the deleted user's references and removes the match reference while preserving the categorical case record. The publication marker survives participant deletion to prevent republishing.

A worker deletes queued objects through the Storage API and acknowledges only after the object is gone. Multiple attempts are safe. Operators can purge an expired cycle's participant data or closed moderation cases using explicit cutoffs. No retention schedule is seeded.

## Local verification

On a disposable local Supabase stack, apply the migrations with `supabase start` or `supabase db reset --local`. Run the SQL files with `psql -v ON_ERROR_STOP=1` using the local administrative database connection. `01_access_and_integrity.sql` rolls back its test data. `02_concurrency.sql` commits fixtures so two `dblink` sessions can see them, then cleans them up. Set the session variable `app.test_dblink_conninfo` to the same disposable local server's connection parameters with permission to switch to the test roles. The script adds the current database name to that connection string.

For the HTTP suite, copy `.env.example` to `.env.local` and fill in the local keys. Run `npm run build` and `npm run start -- --hostname 127.0.0.1 --port 3210`, then run `node --env-file=.env.local supabase/integration/auth-storage.mjs`. The suite uses disposable users and leaves its isolated university and cycle fixtures in the local database.

## Decisions for review

- Approved campus domains, additional eligibility rules, re-verification cadence, age requirements, and whether one account may hold several active campus memberships.
- Profile fields to reveal, profile limits, weekly timing and pool thresholds, criteria and weights, and handling of repeated pairings across weeks.
- Contact channels and access duration, moderator workflow, and KVKK retention or deletion requirements. Set the per-cycle windows and limits and the per-campus catalogs before enabling participation.
