# Contributing

Issues and pull requests are welcome. No CLA. MIT licensed.

## Open an issue

Use [New issue](https://github.com/chuckreynolds/claude-secret-guardrails/issues/new/choose). Prefer a template:

- **Missed file pattern** - a secret filename this repo should deny
- **Something leaked / deny failed** - a path or command that should have been blocked
- **Docs mismatch** - README disagrees with the Claude Code version you are on

A blank issue is fine if none of those fit.

Include Claude Code's version, your OS, and whether the Bash sandbox is on. Do not paste real secret values.

## Pull requests

If you change the deny rules, update all three together:

- the README snippet
- `settings-snippet.json`
- `.claude/settings.json`

All three must stay identical. Then update the "what's blocked" table.

Keep patterns on the gitignore spec. Use `//**/` for "this filename, anywhere on disk" and `~/` for a known home-dir location. Extglob (`?(...)`, `!(...)`) is not supported and fails silently - re-run the README smoke test after any pattern edit.
