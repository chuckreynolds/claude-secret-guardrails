# Claude Secret Guardrails

Keep Claude Code away from the secrets it doesn't hide for you: `.env` files, Terraform variables, private keys and credential files.

Claude Code's [sandbox](https://code.claude.com/docs/en/sandboxing) now hides some logins from shell commands by default, such as `~/.ssh` and `~/.aws`. That leaves gaps:

- **Project secrets aren't on that list.** Neither are npm, Docker or Kubernetes logins, or environment variables.
- **The list only covers shell commands.** Claude's own Read tool can still open every file on it.
- **The sandbox is off by default.**
- **Auto mode, now the default, [allows reading `.env`](https://code.claude.com/docs/en/permission-modes#what-the-classifier-blocks-by-default).** A deny rule still blocks it, in every mode.

This repo fills those gaps with two settings files, an installer and a test.

## Install

Run this in your own terminal. It needs `jq`.

```bash
git clone https://github.com/chuckreynolds/claude-secret-guardrails
cd claude-secret-guardrails
./install.sh            # deny rules only
./install.sh --sandbox  # deny rules, plus the sandbox (recommended)
```

On native Windows, copy the rules from [`settings-snippet.json`](settings-snippet.json) into `~/.claude/settings.json` by hand.

The installer merges into `~/.claude/settings.json`, keeps what you already have, and saves a backup. Add `--dry-run` to preview. To update, pull and run it again.

Don't ask Claude to run it: the rules stop Claude from editing its own settings, on purpose.

Then check that it works:

```bash
./smoke-test.sh            # the deny rules you installed
./smoke-test.sh --sandbox  # the same, plus shell commands in the sandbox
```

The test uses fake secrets in a temporary folder and runs one short Claude session on your account. Run it after a Claude Code upgrade or any change to a pattern: a pattern that matches nothing gives no warning.

## What each file does

| | [`settings-snippet.json`](settings-snippet.json) | plus [`settings-sandbox.json`](settings-sandbox.json) |
|---|---|---|
| Read, Edit and Write tools | Blocked | Blocked |
| `cat .env`, `cat < .env`, `echo x > .env` | Blocked | Blocked |
| `python -c "open('.env')"`, `grep -r`, `xxd` | **Not blocked** | Blocked by the operating system |
| Retrying a command outside the sandbox | | Blocked |
| npm, Docker and Kubernetes logins, `.netrc`, `.pypirc` | Not blocked | Hidden from shell commands |
| Token variables such as `GITHUB_TOKEN` | Not blocked | Removed from shell commands |

Tested on Claude Code 2.1.345, on macOS and on Linux in a container. The sandbox doesn't run on native Windows, where you get the first column only.

## What's blocked

| Pattern | Why |
|---|---|
| `.env*` | App secrets. Also catches `.envrc` and [`.env.example`](#envexample) |
| `*.tfvars`, `*.tfvars.json` | Cloud credentials in Terraform variables |
| `.tokens.json`, `credentials.json` | Saved API tokens and service accounts |
| `*.pem`, `id_rsa*`, `id_ed25519*`, `id_ecdsa*`, `id_dsa*` | Private keys |
| `~/.ssh/**`, `~/.aws/credentials` | SSH and AWS logins |
| `.git-credentials`, `.git/config` | Git passwords, and tokens saved in remote URLs |
| Claude Code's settings and hooks (edit only) | So a session can't delete these rules |

To add a pattern, add both `Read(//**/name)` and `Edit(//**/name)`. Start it with `//**/` to match anywhere on disk. Without the `//` it only matches inside the current project. Patterns use [gitignore syntax](https://code.claude.com/docs/en/permissions#how-path-patterns-match), so `?(...)` and `!(...)` never match.

## Using the sandbox

With the sandbox on, Claude Code [adds your `Read` deny rules to it](https://code.claude.com/docs/en/sandboxing#permission-rules), so they bind every program a command starts. That has consequences:

- **Your own code can't read secrets either.** A dev server or test that loads `.env` fails when Claude runs it. Run it yourself.
- **Some tools don't work in the sandbox.** `docker` never does, and `gh`, `terraform` or Git over SSH may not. Add the ones you trust to [`sandbox.excludedCommands`](https://code.claude.com/docs/en/sandboxing#run-commands-outside-the-sandbox-with-excludedcommands).
- **The snippet has to make exceptions.** On their own, the `.git/config` and `*.pem` rules break Git and HTTPS in the sandbox. `sandbox.filesystem.allowRead` reopens those files for shell commands only, so use a credential helper instead of a token in a remote URL. We found these by testing 2.1.345, and an update could change them. If a command reports a certificate error, add its certificate bundle to `allowRead`.
- **Linux ignores `//**/` patterns in the sandbox.** `settings-sandbox.json` repeats them from `~/`, so secrets outside your home folder aren't covered, and a script can still create a new secret file.
- **Hidden logins and tokens stop working there.** Tools such as `npm`, `kubectl` and `gh` can't sign in with them inside the sandbox.
- **A project can make exceptions too.** Its `allowRead` can reopen a file to shell commands that your settings deny. The Read tool still refuses it.

For a stricter setup, set [`permissions.blockReadsOutsideWorkingDirectories`](https://code.claude.com/docs/en/settings-reference#permissions-blockreadsoutsideworkingdirectories) to `true`. Claude then can't read outside the current project, and project exceptions are ignored. It also stops Claude from looking at your other repos.

To hide another login or variable, add it to [`sandbox.credentials`](https://code.claude.com/docs/en/sandboxing#add-your-own-credential-entries). On Linux, avoid `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB`: it turns off the sandbox's built-in list.

## `.env.example`

It's blocked too. Claude Code does support `!` exceptions, but [they can't reach a rule that starts with `//`](https://code.claude.com/docs/en/permissions#special-characters-and-negation). Rename the file to `example.env` and Claude can read it.

## What this doesn't stop

- **MCP servers, hooks and mods.** They run outside the sandbox. Deny an MCP server's file tools by name, such as `mcp__filesystem__read_file`.
- **Secrets with names we don't know.** It's a list of patterns.
- **Commands you type with `!`.** They usually run outside the sandbox.
- **Anything already in the conversation.** Once Claude has seen a secret, replace it.

The best protection is still to keep real secrets off the machine, in a secret manager.

## For teams

Users can edit their own settings. To enforce these rules, put them in [managed settings](https://code.claude.com/docs/en/managed-settings), along with `sandbox.failIfUnavailable: true` so Claude Code won't start without the sandbox.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md), or [open an issue](https://github.com/chuckreynolds/claude-secret-guardrails/issues/new/choose).

The rules that protect Claude Code's own settings are based on Wikimedia's [wmf-claude](https://gitlab.wikimedia.org/repos/product-safety-and-integrity/wmf-claude).

Using Grok? See [grok-secret-guardrails](https://github.com/chuckreynolds/grok-secret-guardrails). The rules aren't interchangeable.

[MIT licensed](LICENSE).
