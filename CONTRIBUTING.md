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

If you change the deny rules:

1. Edit `settings-snippet.json`, then copy it over `.claude/settings.json`. The two must stay identical.
2. Add the same filename under `denyRead` in `settings-sandbox.json`, starting with `~/**/`. Linux needs it.
3. Update the "What's blocked" table in the README.
4. Run `./smoke-test.sh --shipped --sandbox`, and say in the pull request which OS and Claude Code version you ran it on.

If a pattern could match a file that common tools need, such as a certificate bundle, check that those tools still work in the sandbox. Every `Read` deny also applies to them there.

Patterns use gitignore syntax. Use `//**/` for "this filename, anywhere on disk" and `~/` for a known home-dir location. Extglob (`?(...)`, `!(...)`) never matches, and fails silently.
