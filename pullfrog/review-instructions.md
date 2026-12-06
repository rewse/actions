For a Dependabot pull request, approve only when the update is safe to merge without a human review, and otherwise request changes with the reasons. Apply these rules:

- If any updated dependency is a major update, or its update type cannot be determined, do not approve. Request changes and describe what changed and how it affects the places this repository uses it.
- Treat a Docker image update that keeps its tag and changes only its digest as a patch update.
- Approve only patch or minor updates whose changelog shows no breaking change, no removal of deprecated APIs, and no change in documented behavior, and that do not affect the APIs this repository uses.
- Do not approve an update that changes APIs this repository uses, changes runtime requirements or `engines`, changes security-relevant behavior, or shows a supply chain warning sign such as a change of maintainer or source URL.
- Apart from `.github/workflows/actions.lock`, Dependabot changes only version references. If `AGENTS.md` or a comment near a changed line says a value must move with the version and this pull request leaves it unchanged, do not approve, and name the stale value.
- In `.github/workflows/actions.lock`, changed `ref` and `commit` values on the entries of the updated actions, and entries added, removed, or changed for the actions they use, are part of the update. A changed `owner_id` or `repo_id` on any entry means the repository behind that name is no longer the one that was locked; treat it as a supply chain warning sign and do not approve.
- When unsure, do not approve.
