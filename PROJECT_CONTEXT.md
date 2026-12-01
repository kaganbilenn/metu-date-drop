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
- [ ] Database schema
- [ ] University email authentication
- [ ] Profile and onboarding
- [ ] User dashboard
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
- Initial Supabase migrations and SQL tests are in the working tree. They previously passed on PostgreSQL 17 with minimal Auth and Storage fixtures.
- Real Supabase integration validation was blocked on December 1, 2026. Docker Desktop 4.99.0 failed to start its engine with `VZErrorDomain Code=1` during Rosetta installation. Installed Supabase CLI versions 3.4.0 and 2.122.1 rejected `start --runtime native`. The real migrations, SQL suites, Auth Admin, and Storage URL tests could not run. Lint, type checking, and the production build passed.

## Pending Decisions
- Exact university email verification rules.
- Age eligibility and legal requirements.
- Matching criteria and scoring weights.
- Weekly drop schedule.
- Visual identity and branding.
- KVKK compliance and data retention policies.
