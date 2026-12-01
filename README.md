# METU Date Drop

A campus social platform for METU students.

## Local setup

Use npm with Node.js 22.13 or later in the 22.x series, or Node.js 24 or later.

```sh
npm ci
npm run dev
```

Open [http://localhost:3000](http://localhost:3000) for the landing page. Authentication requires a local Supabase stack.

## Local student authentication

Start Supabase with `supabase start`. For an existing local database, restart the stack for the Auth config changes, run `supabase migration up --local`, and apply `supabase/seed.sql` to the local database if the pilot was never seeded.

Copy `.env.example` to `.env.local` and fill in the local keys from `supabase status`. Keep the service-role key server-side. Run `npm run dev -- --hostname 127.0.0.1 --port 3210`, open [the login page](http://127.0.0.1:3210/login), and retrieve the code in [Mailpit](http://127.0.0.1:54324). The provisional local rule is `e` followed by six digits at `metu.edu.tr`. Auth applies a one-minute resend cooldown and a ten-minute code expiry.

For integration tests, build and run the production server locally on port 3210, then run `node --env-file=.env.local supabase/integration/student-auth.mjs`. The script exercises the local Auth API, reads test codes from Mailpit, and removes its Auth fixtures afterward. The SQL suites in `supabase/tests` include enrollment closure and repeat provisioning checks.

Keep hosted Auth signups disabled and enrollment rules closed until eligibility, age, and legal requirements are approved. The Auth hook checks the exact university domain and configured local-part pattern. The database provisions a membership atomically on first email confirmation and preserves prior status on repeat confirmation. The local seed and local Auth configuration are for development. Student email transfers are disabled pending a reviewed re-verification flow.

After signing in, use `/onboarding`, `/profile`, and `/dashboard`. Apply the local seed to make the provisional pilot options available. See [onboarding settings](DATABASE_ARCHITECTURE.md#onboarding-settings) for configuration releases and media cleanup. Run `node --env-file=.env.local supabase/integration/profile.mjs` against the local production build on port 3210 for the profile HTTP suite.

The local seed also adds labeled Date Drop and Friend Drop demo cycles for the current study week. See [weekly Drop settings](DATABASE_ARCHITECTURE.md#weekly-drop-settings) for scheduling and eligibility. Run `node --env-file=.env.local supabase/integration/weekly-drops.mjs` against the local production build for participation tests.

## Checks

```sh
npm run lint
npm run typecheck
npm run build
```
