# AGENTS.md

## Project
METU Date Drop is a university-exclusive social platform with verified student accounts, weekly romantic matching, friendship matching, and student profiles. Start with METU and support future expansion to other universities.

## Context & Token Efficiency
- Read only files relevant to the current task.
- Use targeted searches instead of scanning the entire repository.
- Avoid rereading unchanged files unnecessarily.
- Do not load the entire Obsidian vault or conversation history.
- Keep explanations and summaries concise.
- Avoid unnecessary tool calls and excessive planning.

## Development
- Prioritize MVP features and practical solutions.
- Follow existing architecture and coding conventions.
- Make the smallest correct change.
- Avoid unrelated refactoring and premature optimization.
- Reuse existing components, utilities, and dependencies.
- Do not introduce unnecessary abstractions or packages.
- Keep the architecture compatible with multiple universities.
- Ask for approval before major architectural changes.

## Security & Privacy
- Never expose credentials, secrets, or personal user data.
- Enforce authentication and authorization on the server.
- Keep university data properly isolated.
- Validate user inputs.
- Protect profile visibility, matching preferences, and contact information.
- Never sacrifice security for speed or token efficiency.

## Testing
- Run relevant tests, linting, and type checks.
- Test critical authentication and matching flows.
- Never claim that unverified functionality works.
- Report failures and blockers clearly.

## Documentation & Memory
- Update documentation only when meaningful information changes.
- Record confirmed architectural and product decisions.
- Do not save every conversation or temporary idea.
- Avoid duplicate documentation.
- Keep project context short and up to date.

## Communication
- Execute clear tasks without unnecessary clarification.
- State important assumptions.
- Avoid repeating the user's request.
- Report completed changes, test results, blockers, and next steps concisely.
- Communicate with the user in Turkish.
- Use English for code, identifiers, and technical documentation.
