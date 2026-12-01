# METU Date Drop — Project Context

## Product Vision
A university-exclusive social platform that helps students build romantic relationships and friendships through weekly matching. Launch at METU first and expand to other universities later.

## Core MVP Features
- University email verification.
- Student profiles with photos, department, interests, hobbies, and bio.
- Weekly opt-in romantic matching (Date Drop).
- Independent friendship matching (Friend Drop).
- Preference-based compatibility algorithm.
- Weekly match reveal and mutual acceptance.
- Contact information revealed only after mutual acceptance.
- User blocking, reporting, and moderation.
- Basic admin dashboard.

## Technology Stack
- Frontend: Next.js (App Router), TypeScript, Tailwind CSS.
- Backend: Next.js server-side functionality.
- Database: PostgreSQL via Supabase.
- Authentication: Supabase Auth.
- Storage: Supabase private storage.
- Deployment: Vercel.
- Version control: GitHub.
- Package manager: npm.

## Architecture
- Start with a modular monolith.
- Support multiple universities from the beginning.
- Isolate university-specific users and matching pools.
- Keep matching logic independent from the UI.
- Use server-side authorization and database access policies.
- Avoid microservices and unnecessary infrastructure during MVP.

## Product Principles
- Privacy and safety by design.
- Simple, mobile-first user experience.
- No endless swiping.
- Prioritize meaningful connections over engagement metrics.
- No in-app messaging required for MVP.
- Validate product decisions through a small campus pilot.

## Development Roadmap
- [x] Project foundation
- [x] Database schema
- [x] University email authentication
- [x] Profile and onboarding
- [x] User dashboard
- [ ] Matching engine
- [ ] Date Drop and Friend Drop flows
- [ ] Safety and moderation
- [ ] Admin dashboard
- [ ] Closed beta
- [ ] Public launch

## Current State
- The foundation is in place with Next.js App Router, TypeScript, Tailwind CSS, ESLint, npm, `src/`, and the `@/*` alias. The Turkish landing page is available at `/`, setup is in `README.md`, and Git ignores `.env*` files.
- `npm run dev` served `/` with HTTP 200 on loopback. The landing page and its Tailwind stylesheet were verified over HTTP. Lint, type checking, and the production build passed.
- The managed sandbox denied loopback binding. An approved local run verified Turbopack in development, and the production build script uses webpack because Turbopack's build worker could not bind a port here. `next dev` appended a generated section to `AGENTS.md` during verification. The original file was restored afterward.
- npm warns that ESLint 9 is no longer supported. The current Next.js lint configuration pulls in plugins whose peer dependencies cap ESLint support at 9.
- All three migrations and both SQL suites passed on the real local Supabase stack. The HTTP suite verified Auth Admin deletion, private Storage policies, and photo access revocation after a block, decline, expiration, and suspension. Lint, type checking, and the production build passed.
- The private photo endpoint checks authorization on every bearer-authenticated request and streams uncached bytes. Client-side Storage signing is denied. A privileged signed URL created by the test survived blocking and was denied after object deletion. See the [database architecture](DATABASE_ARCHITECTURE.md) for the local test commands and legacy URL handling.
- University OTP login and SSR sessions are in place. The real local Supabase and Mailpit suites verified registration, Auth API eligibility enforcement, provisioning, session refresh and logout, and suspended and revoked membership handling. The provisional `e[0-9]{6}@metu.edu.tr` rule is enabled by the local seed only. Hosted enrollment stays closed pending eligibility, age, and legal decisions.
- Versioned campus onboarding, private drafts, profile editing and preview are in place. The local pilot uses 1–4 photos, 3–10 interests, and an optional 300-character bio. Departments use free text pending a reviewed catalog. See [onboarding settings](DATABASE_ARCHITECTURE.md#onboarding-settings) for configuration and cleanup.
- The protected dashboard displays independent Date Drop and Friend Drop cycles, database-backed countdowns, and profile completion. Joins are limited to labeled local test cycles with explicitly resolved test eligibility. Production participation remains closed pending reviewed criteria. See [weekly Drop settings](DATABASE_ARCHITECTURE.md#weekly-drop-settings).
- Real local Supabase SQL and HTTP suites passed for configuration changes, draft isolation, profile publication, photo sanitization, concurrent upload limits, cleanup, and Auth and Storage regressions. A 390px Chromium smoke test verified navigation and client-side compression. Lint, type checking, and the production build passed.
- Weekly Drop validation passed on real local Supabase. Five SQL suites, four HTTP suites, a 390px Chromium countdown check, lint, type checking, and the production build passed.

## Pending Decisions
- Exact university email verification rules.
- Age eligibility and legal requirements.
- Matching criteria and scoring weights.
- Weekly drop schedule.
- Visual identity and branding.
- KVKK compliance and data retention policies.
