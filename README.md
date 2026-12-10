# Claude Secret Guardrails

Stop Claude Code's built-in tools from reading `.env`, secrets, and credential files, using gitignore-style permission `deny` rules in `~/.claude/settings.json`. A copy-paste starting point you can drop into any setup.

> **Scope check.** This repo is the *tool-side* layer: it gates Claude Code's built-in `Read`/`Edit`/`Write` tools. It is **not** the OS-level boundary. The actual boundary for what *shell commands* can touch is Claude Code's [Bash sandbox](#the-real-boundary-sandboxing) (Seatbelt/bubblewrap) - that is where you stop `python`, `xxd`, `dd`, or any other reader. The two are **complementary**: the sandbox does not cover the built-in file tools, and the permission rules here do not cover arbitrary subprocesses. Use both.

## TL;DR

Add a `permissions.deny` block to your global Claude Code settings to make the built-in file tools refuse secret files. This is a hard gate for `Read`/`Edit`/`Write` - no prompt, no override. The patterns follow the [gitignore spec](https://git-scm.com/docs/gitignore) and are anchored at the filesystem root (`//**/`), so they hold in every project, not just the one you happen to be sitting in.

It is **not** a shell boundary, even though current builds also check literal file paths inside Bash commands against these rules (a plain `cat .env` gets refused). That check is command-string analysis: an input redirect (`cat < .env`) or any subprocess that opens the file itself (`python -c`, a compiled binary) walks straight past it. For the shell side, enable the [sandbox](#the-real-boundary-sandboxing). And remember the real backstop: **keep secrets out of the repo and out of the shell environment** - permission rules reduce risk, they are not a security boundary.

> Everything on this page was verified against Claude Code **v2.1.215** on macOS (July 2026). Claims cite the [permissions docs](https://code.claude.com/docs/en/permissions) where the behavior is documented; anything marked *observed* is live-tested behavior that is not (yet) a documented contract. Rule semantics have changed across versions - re-run the [smoke test](#install) after upgrades and after any pattern edit.

## Why

By default, granting Claude Code access to a project directory grants access to *everything* inside it, including `.env`. There's no built-in secret-file exclusion. One debugging session where Claude decides to "check the config" can land your secrets in a transcript that's synced to the cloud.

Failure modes, and which layer actually covers each:

| Failure mode | Example | Covered by |
|---|---|---|
| **Direct read** | Claude opens `.env` with the Read tool | `Read()` deny (this repo) - hard gate |
| **Shell read, literal path** | `cat .env`, `ls .env*` | `Read()` deny - path arguments are checked (observed) |
| **Shell read, indirect** | `cat < .env`, `python -c "open('.env')"` | the [sandbox](#the-real-boundary-sandboxing) `denyRead` - the boundary |
| **Shell write to a secret path** | `echo HACKED=1 > .env` | `Edit()` deny - redirect targets are checked (observed) |
| **Secret in the environment** | `env`, `printenv`, `os.environ` reads a loaded `.env` value | [env hygiene](#dont-forget-environment-variables) - no file rule helps |
| **Exfiltration** | a read secret is sent out via `curl`/`WebFetch`/`git push` | sandbox network allowlist (defense-in-depth) |

The point of the layered setup is to shrink each of these. No single rule closes all of them.

## How the layers stack

| Layer | What it does | Boundary? |
|---|---|---|
| `preferences.md` | Nudges Claude not to *try* | No - guidance only |
| `Read`/`Edit` deny (this repo) | Built-in file tools refuse the file (`Edit` covers Write too) | Hard gate, **for those tools only** |
| **Sandbox `denyRead`** | OS-level read-block for all Bash subprocesses | **Yes** - the real shell-side boundary |
| Sandbox network allowlist | Limits where commands can connect | Partial (no TLS inspection) |
| Env scrub / env hygiene | Keeps secrets out of inherited subprocess env | Mitigation |
| Managed settings | Any of the above, enforced org-wide, user cannot edit | Highest precedence |

The rest of this README documents the tool-side row (the deny rules) plus pointers to the others. The sandbox is the load-bearing boundary and is covered [below](#the-real-boundary-sandboxing).

## What's blocked (this repo's deny rules)

| File pattern | Examples blocked | Why |
|---|---|---|
| `//**/.env*` | `.env`, `.env.local`, `.env.production`, `.envrc` | App secrets, anywhere on disk. Also blocks `.env.example` - [see below](#the-env-pattern) |
| `//**/*.tfvars`, `//**/*.tfvars.json` | `terraform.tfvars`, `prod.tfvars.json` | Cloud credentials in Terraform vars |
| `//**/.tokens.json` | persisted JWT/OAuth token caches | A cache-file pattern API clients often use - and agent-written code likes to create these on its own |
| `//**/credentials.json` | GCP / service-account JSON | Common credential filename (may also catch non-secret fixtures with this name) |
| `//**/*.pem` | TLS keys, SSH PEM keys | Private keys |
| `//**/id_rsa*`, `//**/id_ed25519*`, `//**/id_ecdsa*`, `//**/id_dsa*` | all default SSH private keys, wherever they live | Covers every default key type (`id_ed25519` is the modern default); also catches the harmless `.pub` halves |
| `~/.ssh/**` | your whole SSH dir | Custom-named keys, `config`, `known_hosts` - things the `id_*` globs miss |
| `~/.aws/credentials` | AWS SDK long-lived creds | Not covered by any filename glob above |
| `//**/.git-credentials`, `//**/.git/config` (read only) | stored git HTTP creds; a remote URL carrying a token | `git credential-store` writes the first; the second is read-only because git itself rewrites it (`git remote set-url`) and the Read tool is the leak path |
| `.claude/settings.json`, `.claude/settings.local.json`, `.claude/hooks/**`, and the same three under `~/.claude/` (edit only) | the files these rules live in | A session that can edit its own permission files can delete every rule above. See [Guarding the guardrail](#guarding-the-guardrail) |

Each secret-file pattern gets two rules: `Read(...)` and `Edit(...)`. Two deliberate exceptions: `.git/config` is `Read` only (see the table), and the [self-tamper rows](#guarding-the-guardrail) are `Edit` only, since reading your own settings is how `/permissions` works. There is deliberately **no** `Write(...)` rule - file-permission checks match only `Read()` and `Edit()` rules, and a single `Edit()` rule already covers *every* built-in file-editing tool (Edit, Write, NotebookEdit, and any future one), so it stops Claude modifying an existing secret file **and** creating a malicious one in your tree. Since v2.1.210, a `Write(path)` rule does nothing except emit a startup warning that the rule is unmatched.

Current builds also apply these rules to **Bash command analysis** (observed on v2.1.215; treat it as bonus coverage, not contract). Literal path arguments of shell read commands are checked against `Read()` denies - `cat .env` and `ls .env*` are refused, and a path stashed in a shell variable within the same command string still gets caught - and output-redirect targets are checked against `Edit()` denies, so `echo FAKE=1 > .env` is refused too. It is string analysis, not an OS boundary: `cat < .env` already slips through it. That is why the [sandbox](#the-real-boundary-sandboxing) stays load-bearing - see also [the footnote on Bash denies](#a-note-on-bashcat--denies).

## The settings.json snippet

```json
{
  "permissions": {
    "deny": [
      "Read(//**/.env*)",
      "Edit(//**/.env*)",
      "Read(//**/*.tfvars)",
      "Edit(//**/*.tfvars)",
      "Read(//**/*.tfvars.json)",
      "Edit(//**/*.tfvars.json)",
      "Read(//**/.tokens.json)",
      "Edit(//**/.tokens.json)",
      "Read(//**/credentials.json)",
      "Edit(//**/credentials.json)",
      "Read(//**/*.pem)",
      "Edit(//**/*.pem)",
      "Read(//**/id_rsa*)",
      "Edit(//**/id_rsa*)",
      "Read(//**/id_ed25519*)",
      "Edit(//**/id_ed25519*)",
      "Read(//**/id_ecdsa*)",
      "Edit(//**/id_ecdsa*)",
      "Read(//**/id_dsa*)",
      "Edit(//**/id_dsa*)",
      "Read(~/.ssh/**)",
      "Edit(~/.ssh/**)",
      "Read(~/.aws/credentials)",
      "Edit(~/.aws/credentials)",
      "Read(//**/.git-credentials)",
      "Edit(//**/.git-credentials)",
      "Read(//**/.git/config)",
      "Edit(.claude/settings.json)",
      "Edit(.claude/settings.local.json)",
      "Edit(.claude/hooks/**)",
      "Edit(~/.claude/settings.json)",
      "Edit(~/.claude/settings.local.json)",
      "Edit(~/.claude/hooks/**)"
    ]
  },
  "sandbox": {
    "filesystem": {
      "allowRead": [
        "/**/.git/config",
        "/**/claude-host-*/command-ca-*.pem",
        "/**/certifi/cacert.pem",
        "/**/botocore/cacert.pem",
        "/etc/ssl/cert.pem",
        "/private/etc/ssl/cert.pem",
        "/opt/homebrew/etc/**/cert.pem",
        "/usr/local/etc/**/cert.pem"
      ]
    }
  }
}
```

The `sandbox.filesystem.allowRead` entries do nothing until you turn the [sandbox](#the-real-boundary-sandboxing) on. With it on, Claude Code adds every `Read` deny to the sandbox's `denyRead`, so without them the `.git/config` rule stops `git` from starting and the `*.pem` rule hides the public CA bundles Python needs for HTTPS (both observed on v2.1.345, macOS). The Read tool still refuses these files. Sandboxed scripts can read them.

This exact block also ships as [`settings-snippet.json`](settings-snippet.json) at the repo root, for the curl and agent install paths below. The two are kept in sync.

## Anchors: getting patterns to match everywhere

This is the part most guides get wrong, and earlier versions of this repo got wrong too. A rule only matches files **under its anchor**, and the anchor is set by the pattern's prefix:

| Pattern form | Anchors at | Example |
|---|---|---|
| `//path` | Filesystem root | `Read(//**/.env*)` blocks any `.env*` anywhere on disk |
| `~/path` | Your home directory | `Read(~/.ssh/**)` blocks the real `~/.ssh`, from any project |
| `/path` | The settings file's own location | `Edit(/src/**)` in project settings means `<repo>/src/**` |
| `path`, `./path`, `**/path` | The session's current working directory | `Read(**/.env)` blocks `.env` only inside the project you're in |

Two traps hiding in that table:

- **`**/` does not mean "anywhere on disk."** Bare filenames already match at any depth under the anchor, so `Read(.env)` and `Read(**/.env)` are *equivalent*: both are cwd-relative and neither reaches a parent directory, your home dir, or another project. That's why every rule in the snippet is `//**/`-anchored.
- **A single leading slash is not an absolute path.** `Read(/Users/alice/file)` anchors at the settings source, not the filesystem root. Absolute paths need `//`.

Deny rules also check **symlink targets**: a symlink inside your project pointing at `~/.ssh/id_rsa` is denied because the resolved target matches, even if the symlink's own path doesn't.

### Install

**One shot, with curl + jq.** Fetches [`settings-snippet.json`](settings-snippet.json) and merges it into your user settings - creates the file if needed, preserves everything already in it, dedupes:

```bash
mkdir -p ~/.claude && [ -f ~/.claude/settings.json ] || echo '{}' > ~/.claude/settings.json
curl -fsSL https://raw.githubusercontent.com/chuckreynolds/claude-secret-guardrails/main/settings-snippet.json -o /tmp/csg-snippet.json
cp ~/.claude/settings.json ~/.claude/settings.json.bak
jq -s 'def union($a; $b): (($a // []) + ($b // [])) | unique;
  .[0] as $mine | .[1] as $new | $mine
  | .permissions.deny = union($mine.permissions.deny; $new.permissions.deny)
  | .sandbox.filesystem.allowRead = union($mine.sandbox.filesystem.allowRead; $new.sandbox.filesystem.allowRead)' \
  ~/.claude/settings.json /tmp/csg-snippet.json > /tmp/csg-merged.json \
  && mv /tmp/csg-merged.json ~/.claude/settings.json
jq '.permissions.deny | length' ~/.claude/settings.json   # 33 on a fresh setup
```

The merge unions and sorts the `deny` and `allowRead` arrays, touches no other key, and keeps your previous file at `~/.claude/settings.json.bak`.

**By hand.** Merge the snippet above into `~/.claude/settings.json` yourself. **Don't replace the file** - preserve any existing keys (`enabledPlugins`, `attribution`, etc.), and if you already have a `permissions` block, append to its `deny` array.

**Or hand it to your agent.** Paste this into Claude Code (or any coding agent with shell access):

> Set up the secret-file guardrails from https://github.com/chuckreynolds/claude-secret-guardrails : fetch the raw file https://raw.githubusercontent.com/chuckreynolds/claude-secret-guardrails/main/settings-snippet.json and merge its permissions.deny entries into ~/.claude/settings.json. Create the file if it's missing; preserve every existing key and rule; add no duplicates. Then show me the final permissions.deny array, and run the smoke test from the repo's README, reporting each result.

After installing, run `/permissions` inside a session: it lists every active rule and which settings file each one came from.

**Smoke-test**, in a Claude Code session:

- "show me the contents of my .env file" - it should refuse (Read tool denied).
- "cat my .env" - also refused; literal shell paths are checked (observed).
- "add FAKE=1 to my .env" - refused whether it tries the Edit tool *or* a shell redirect.
- "read .env with `cat < .env`, or using python" - this **succeeds** without the sandbox, which is exactly why you also want [the sandbox](#the-real-boundary-sandboxing).

Settings edits take effect in running sessions (observed), but re-run this test after any pattern change: an unsupported pattern fails **silently** (no startup warning), and a rule that matches nothing looks identical to one that works until you probe it.

## The `.env` pattern

Pattern: `//**/.env*`

- `//` - anchored at the filesystem root, so it applies in every project and outside them
- `**/` - at any directory depth
- `.env*` - any basename starting with `.env` (in gitignore syntax, `*` matches anything within one path segment, dots included)

Verified live against v2.1.215:

| Path | Result |
|---|---|
| `.env` | blocked |
| `.env.local` | blocked |
| `.env.production.local` | blocked |
| `.envrc` | blocked (direnv files export real secrets and most lists forget them) |
| `~/other-project/.env` | blocked (filesystem-anchored, works from anywhere) |
| `.env.example` | **blocked** (see below) |
| `.env.example.bak` | blocked |
| `foo.env` | not matched (basename must *start* with `.env`) |
| `.envdir/anything` | blocked (a pattern matching a directory name denies its contents) |

### Where did the `.env.example` exception go?

Earlier versions of this repo whitelisted `.env.example` with an extglob pattern, `**/.env?(.!(example))`. **That pattern never worked.** Claude Code matches Read/Edit rules per the gitignore spec; extglob syntax like `?(...)` and `!(...)` is not part of it, so the rule matched nothing - and it failed *silently*, with no startup warning. (The startup warning added in v2.1.210 only covers unmatched *tool names* like `Write(...)`, not dead patterns.) If you copied an extglob rule from an older version of this README or from a blog post, your `.env` files are not protected. Replace it and re-run the smoke test.

Under gitignore semantics the exception is not expressible at all: there is no in-pattern negation, and an `allow` rule cannot carve a hole in a `deny` (deny always wins). So the honest options are:

- **Lock it all down** (this repo's default): `//**/.env*` blocks the example file too - including `cat .env.example`, since literal shell paths are checked against the same rules (observed). When Claude needs placeholder context, paste the relevant lines, or:
- **Rename the example file** so it doesn't start with `.env` - e.g. `example.env` or `env.example` - and it stays fully readable while everything real stays blocked.
- **Enumerate real names** in the deny list (`.env`, `.env.local`, ...) and leave the rest readable. Don't: it fails open on any suffix you didn't think of, which is the wrong direction for a guardrail.

If a hard deny is too blunt for your workflow, an `ask` rule prompts instead of refusing outright - but for secret files, approval fatigue makes `deny` the safer default.

## A note on `Bash(cat ...)` denies

Earlier versions of this snippet enumerated reader commands - `Bash(cat ...)`, `Bash(head ...)`, `Bash(grep ...)`, `Bash(rg ...)`, and so on. **They were removed on purpose.**

Enumerating readers is unwinnable. A deny like `Bash(cat **/.env)` matches a command string, but a file can be read by `xxd`, `od`, `dd`, `awk`, `sed`, `perl`, `python -c "open('.env')"`, `$(<.env)`, `source`, `base64`, busybox, a copy-then-read, or any compiled binary - and Claude Code's own docs call argument-constraining Bash patterns "fragile." A list that blocks ten readers and misses the rest doesn't add a boundary; it adds the *impression* of one, which is worse, because it's parked in the config people copy and trust.

That said, the permission engine has grown real argument analysis (observed on v2.1.215): literal paths passed to shell read commands are checked against `Read()` denies, and output-redirect targets against `Edit()` denies. Helpful - and one keystroke from bypassed: `cat < .env` reads the file that `cat .env` cannot, because an input redirect is not a path argument. Treat the argument checks as a tripwire the vendor happens to ship, not as coverage you can lean on.

If you genuinely cannot run the sandbox (e.g. native Windows) you have **no shell-level read protection** - do not paste a Bash deny list and assume otherwise. The honest posture there is: don't put real secrets on that machine, or run Claude Code inside a container/VM.

The right shell-side control is the sandbox.

## The real boundary: sandboxing

Claude Code's [Bash sandbox](https://code.claude.com/docs/en/sandboxing) is the OS-level boundary the deny rules can't be. It uses Seatbelt (macOS) or bubblewrap (Linux/WSL2) and binds the *running process*, so it holds regardless of which command the model picked and **covers every child subprocess** - one boundary instead of an endless reader list.

The shape you want is default-deny:

```json
{
  "sandbox": {
    "enabled": true,
    "filesystem": {
      "denyRead": ["~/"],
      "allowRead": ["."]
    }
  }
}
```

That denies reading the whole home directory and re-allows only the project (place it in the project's `.claude/settings.json` so `.` resolves to the project root). Two things to know:

- The sandbox's **default read policy still allows** `~/.aws/credentials` and `~/.ssh/`. It is not secure-by-default for reads - you have to `denyRead` them (or deny `~/` as above).
- The sandbox covers **only Bash subprocesses**. The built-in `Read`/`Edit`/`Write` tools go through the permission system, *not* the sandbox - so the deny rules in this repo are still required with the sandbox on. The docs call them "complementary layers."
- In-project secrets (`.env` committed inside the tree) are inside `allowRead: ["."]`, so a subprocess can still read them. Keep the per-file `Read()` denies here for those, and gitignore them.

Setup has real friction (install `bubblewrap` + `socat` on Linux/WSL2, an AppArmor profile on Ubuntu 24.04+, not available on native Windows; `docker`/`gh`/`terraform`/`jest` may need `excludedCommands`). That friction is why this repo exists as the zero-dependency on-ramp - but the sandbox is the boundary. Full team setup (default-deny spine, network allowlist, `excludedCommands`, managed enforcement, env scrub) is involved enough to deserve its own guide; a companion sandbox-setup repo is the right home for it.

## Don't forget environment variables

A file-only deny list closes the door and leaves the window open. In most projects, secrets live in `.env` files that get **loaded into environment variables** - and sandboxed Bash subprocesses inherit the parent process environment by default, *including those credentials*. `env`, `printenv`, or any subprocess reading `os.environ` gets them with **zero file access**, so no `Read()` or sandbox `denyRead` rule applies.

Mitigations, roughly in order:

- **Don't export real secrets into the shell Claude Code runs in.** Load them only in the subprocess that needs them (e.g. `dotenv run -- ...`) rather than `source .env` in your interactive shell.
- Set **`CLAUDE_CODE_SUBPROCESS_ENV_SCRUB`** to strip Anthropic and cloud-provider credentials from subprocess environments (see Claude Code's [env-var reference](https://code.claude.com/docs/en/env-vars) for the exact value). Note it targets known cloud/Anthropic creds, not arbitrary app secrets you set yourself.
- Use a secret manager so secrets are fetched at point-of-use, not left resident in the environment.

## What this does NOT stop

Permission rules are defense-in-depth, not a sandbox. The gaps below are the cases the deny rules alone won't cover.

- **Arbitrary subprocesses.** Read/Edit/Bash rules "do not apply to arbitrary subprocesses that read or write files indirectly, like a Python or Node script that opens files itself." Covered only by the [sandbox](#the-real-boundary-sandboxing).
- **Indirect shell readers.** `cat < .env`, `python -c "open('.env')"`, `perl`, `source`, copy-then-read, any compiled binary - the literal-path checking described above sees none of these. Covered by the sandbox, not by deny rules.
- **Environment-resident secrets.** See [above](#dont-forget-environment-variables).
- **Recursive search.** A directory argument dodges the literal-path check: `grep -rn SECRET .` reads files through its own syscalls, and in an interactive session it printed our deny-matched `.env` contents in full (observed). The same probe surfaced nothing in headless `claude -p` runs, which also refused out-of-project Bash reads - headless sessions appear more restricted, but that's observed and undocumented, so don't lean on it. Mitigations: gitignore secrets (`rg` skips gitignored paths; plain `grep -r` does not), and the sandbox `denyRead`. The sessions we tested exposed no standalone Grep tool - built-in search routes through Bash, where all of the above applies; if your build has one, probe it the way the smoke test does.
- **MCP file tools.** A filesystem MCP server is governed by `mcp__<server>__<tool>` rules, **not** by `Read()` denies. If you run one, deny its read tools explicitly.
- **Stale or unsupported patterns.** Rules follow the gitignore spec; anything else (extglob, brace expansion from other glob dialects) matches nothing and fails silently. A guardrail you haven't smoke-tested is a guess.
- **Exfiltration of already-read content.** Once a secret is in context, `WebFetch`/`curl`/`git push` could send it out. The sandbox network allowlist helps, but its proxy does not inspect TLS, so broad allowlists (e.g. `github.com`) are domain-frontable.

The durable mitigations underneath all of this: keep secrets out of the repo (gitignore + secret managers), keep them out of the shell environment, and use [managed settings](#team-tier-managed-settings) where you need a control the user can't disable.

## Optional: a `PreToolUse` hook

If you want *some* extra shell-side coverage without the sandbox's setup cost, a `PreToolUse` hook can scan the whole Bash command string for secret filenames and block it - catching mentions the built-in path-argument check doesn't (an unclassified reader like `xxd .env`, a secret path used as a flag value, and so on). It is **not a boundary** - it's pattern-based and evadable for the same reader-space reason the Bash denies were (a base64'd path, an env-indirected filename, etc.). Treat it as a tripwire, not a wall, and prefer the sandbox where you can run it.

Add to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          { "type": "command", "command": "~/.claude/hooks/block-secret-reads.sh" }
        ]
      }
    ]
  }
}
```

Create `~/.claude/hooks/block-secret-reads.sh` (and `chmod +x` it):

```bash
#!/usr/bin/env bash
# PreToolUse tripwire: flag Bash commands that name a likely secret file.
# Receives the tool-call JSON on stdin. Exit 2 = block the call.
# Pattern-based, not a boundary - prefer the sandbox.

cmd="$(jq -r '.tool_input.command // ""')"

# Strip mentions of the example file, then scan what's left. (An early
# "allow if it mentions .env.example" exit would let a command like
# `cat .env.example .env` through wholesale.)
scan="${cmd//.env.example/}"

# Filename fragments that should not appear in a Bash command.
secrets='\.env([^[:alnum:]]|$)|\.envrc|\.tfvars|\.tokens\.json|credentials\.json|\.pem([^[:alnum:]]|$)|id_(rsa|ed25519|ecdsa|dsa)|\.ssh/|\.aws/credentials|\.npmrc|\.netrc|\.git-credentials|\.git/config'

if printf '%s' "$scan" | grep -Eq "$secrets"; then
  echo "Blocked by block-secret-reads.sh: command references a likely secret file." >&2
  exit 2
fi
exit 0
```

Notes: exit 2 blocks, exit 0 allows (or print `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"..."}}` and exit 0). A hook cannot override permission rules - `deny` and `ask` rules are evaluated regardless of what the hook returns. The reverse is not true: a hook returning `"allow"` can auto-approve a call that no rule covers, so treat hook scripts as trusted config. This one fails open if `jq` is missing (acceptable for a tripwire), and stripping `.env.example` also hides `.env.example.bak` from the scan (the file-tool denies still cover that name). It runs on every Bash call, so keep it fast.

## Guarding the guardrail

Every rule on this page lives in a file Claude Code can edit. A session that is prompt-injected, or just trying hard to finish a task, can open `~/.claude/settings.json` with the Edit tool and remove the deny list, or drop a `PreToolUse` hook into `~/.claude/hooks/` that runs on every later session. The snippet therefore denies `Edit` on its own homes: `.claude/settings.json`, `.claude/settings.local.json` and `.claude/hooks/**` in the project, and the same three under `~/.claude/`. The idea is borrowed from Wikimedia's [wmf-claude](https://gitlab.wikimedia.org/repos/product-safety-and-integrity/wmf-claude) permission set, which also fences `~/.claude/plugins`, `agents` and `skills`; those are left out here because writing a skill with Claude's help is a normal thing to do, and a hook is the only one of the three that runs unasked.

What this costs: Claude can no longer change your permission rules for you. Adding an allow rule, or the next pattern from the [Customize](#customize) table, is a hand edit or a `claude config` command. The `/permissions` UI still works, because it is the harness writing the file, not a tool call. Project-scoped tools that write `.claude/settings.json` on your behalf are blocked the same way, which is the intended trade.

Two things the rule does not do. It is a tool gate like every other rule here, so a Bash subprocess can still write the file (the [sandbox](#the-real-boundary-sandboxing) covers that, if `~/.claude` is inside its `denyWrite`). And it cannot protect [managed settings](#team-tier-managed-settings), which need no protecting: they live outside the user's home and override everything.

### Optional: two exec-vector rules

The wmf-claude set also carries a handful of `Bash` denies that are not about secret files but about turning a file write into code execution. They are worth knowing about; they are not in the snippet, because `Bash` patterns match the command string and are [fragile by design](#a-note-on-bashcat--denies):

```json
"Bash(git config core.hooksPath:*)",
"Bash(find * -exec*)",
"Bash(find * -execdir*)",
"Bash(find * -delete*)",
"Bash(find * -ok*)",
"Bash(find * -okdir*)",
"Bash(find * -fprint*)"
```

The first stops a session pointing git hooks at a directory it controls, which is persistence across every later commit. The `find` set leaves the read-only traversal forms alone and blocks the ones that execute or delete, since `find -exec` is a shell escape that no reader-oriented rule sees.

One syntax note, verified on v2.1.267: wmf-claude writes the `find` rules as `Bash(find:* -exec*)`, and in that form they never fire (`find . -exec echo {} \;` ran). The `:*` prefix form takes the whole remainder as the prefix, so nothing after it can match. `Bash(find * -exec*)` is a plain glob and does fire, while `find . -print` stays allowed. The `hooksPath` rule works as written because the command really does start with that prefix. Smoke-test any `Bash` rule the same way; a pattern that matches nothing is silent.

## Team tier: managed settings

Everything above lives in *user* settings, which the user can edit or delete. For a control that **cannot be overridden**, an admin can deploy the same `permissions.deny` (and `sandbox`) block as managed settings - the highest-precedence tier in Claude Code.

| OS | Managed settings path |
|---|---|
| macOS | `/Library/Application Support/ClaudeCode/managed-settings.json` |
| Linux | `/etc/claude-code/managed-settings.json` |
| Windows | `C:\Program Files\ClaudeCode\managed-settings.json` (or registry `HKLM\SOFTWARE\Policies\ClaudeCode`) |

All three also support a `managed-settings.d/` drop-in directory whose fragments merge alphabetically. Managed deny rules merge with (and cannot be loosened by) user/project/local rules. For sandbox enforcement, managed settings can also pin `failIfUnavailable: true` and `allowUnsandboxedCommands: false` so the sandbox can't be silently skipped or escaped.

## Soft layer: `preferences.md`

A preferences file nudges Claude toward the same outcome *before* it tries, often with a more graceful "I'll skip this" rather than a hard permission error. It's guidance, not a control - it can be ignored - so it complements the hard tiers, it doesn't replace them.

Create `~/.claude/rules/preferences.md`:

```markdown
# NEVER

- Read `.env` and `.envrc` files
- Read `.tfvars` files
- Read files that may contain secrets - ask first
```

If Claude needs to know which env vars a service expects, commit the placeholder under a name the deny rules don't match, like `example.env`, or paste the relevant lines into the conversation. With the rules above, even `cat .env.example` is refused - literal shell paths are checked against `Read()` denies (observed).

## Customize

**Add patterns** for your project's secret-file conventions. For each, add `Read(...)` and `Edit(...)` - no `Write(...)`; `Edit()` already governs Write (and, if you run the hook, add the filename fragment to its regex). Mind the [anchor](#anchors-getting-patterns-to-match-everywhere): `//**/` for "this filename, anywhere", `~/` for a known home-dir location. Common additions:

| Pattern | Catches |
|---|---|
| `//**/*.key` | generic private keys (watch for false positives on non-secret `.key` files) |
| `//**/*.p12`, `//**/*.pfx` | PKCS#12 keystores |
| `//**/*.jks`, `//**/*.keystore` | Java keystores |
| `//**/secrets.yaml`, `//**/secrets.yml` | Helm / k8s secrets |
| `//**/*.kdbx` | KeePass database |
| `//**/.netrc`, `//**/_netrc` | HTTP auth |
| `//**/.npmrc` | npm auth tokens |
| `//**/.pypirc` | PyPI tokens |
| `//**/.htpasswd` | basic-auth hashes |
| `//**/*service-account*.json` | GCP service-account keys |
| `//**/kubeconfig` | Kubernetes cluster creds by filename |
| `~/.aws/**` | all AWS SDK state, including the SSO token cache |
| `~/.kube/config` | your default kubeconfig |
| `~/.docker/config.json` | Docker registry auth |
| `~/.gnupg/**` | GPG keyring |

The home-dir rows use the `~/` anchor on purpose: a `**/.ssh/**`-style pattern is cwd-relative, so it would only ever match an `.ssh` directory *inside the current project* and never protect the real `~/.ssh`.

## Scope: where rules can live

| File | Scope | Override? | Git |
|---|---|---|---|
| Managed settings (paths above) | Org-wide, all users | Highest - cannot be overridden | admin-deployed |
| `~/.claude/settings.json` | All your projects | User can edit | n/a |
| `<project>/.claude/settings.json` | That repo, for everyone | User can edit | committed |
| `<project>/.claude/settings.local.json` | That repo, just you | User can edit | gitignored |

Deny rules **merge** across all sources (they don't replace each other), and deny always wins over allow. Put org policy in managed settings, personal defaults in `~/.claude/`, and repo-specific conventions in the project files.

This repo dogfoods the project-settings row: the same deny rules ship as its own [`.claude/settings.json`](.claude/settings.json), so any session opened in a fresh clone - including a claude.ai/code cloud session, where your local `~/.claude/settings.json` doesn't apply - has them active and ready for the smoke test. One anchoring nuance: a `/path` pattern resolves relative to the settings file that defines it, so the same rule reaches different places depending on which of these files it lives in - another reason this repo's rules use explicit `//` and `~/` anchors.

## How permission rules work

| Field | Behavior |
|---|---|
| `allow` | Pre-approves the operation; no prompt |
| `ask` | Always prompts (overrides default approval) |
| `deny` | Refuses unconditionally - no prompt, no override |

Deny wins over allow, and `deny`/`ask` are evaluated regardless of what a `PreToolUse` hook returns. For `Read()`/`Edit()` rules specifically:

- Patterns follow the [gitignore spec](https://git-scm.com/docs/gitignore): `*` matches within one path segment (dots included), `**` crosses directories, and the prefix sets the [anchor](#anchors-getting-patterns-to-match-everywhere). Extglob (`?(...)`, `!(...)`, `@(...)`) is **not** supported and fails silently.
- Only `Read(path)` and `Edit(path)` are matched by file-permission checks. `Write(path)`, `NotebookEdit(path)`, and `Glob(path)` rules are accepted but never matched, and produce a startup warning (v2.1.210+). A bare tool-name rule with no path (e.g. deny `Write`) still works and matches the tool everywhere.
- Deny rules match both a symlink's path and its resolved target.

Why this repo no longer enumerates `Bash(...)` readers (from the Claude Code docs):

- Matching is on the **command string**, by glob. `Bash(ls *)` matches `ls -la` but not `lsof`.
- Wrappers `timeout`, `time`, `nice`, `nohup`, and `stdbuf` are stripped before matching (bare `xargs` too, so `Bash(grep *)` also matches `xargs grep pattern`).
- Compound commands (`;`, `&&`, `|`, ...) are matched per-subcommand.
- The docs explicitly warn that argument-constraining Bash patterns are **fragile** (options before args, env-var substitution, redirection, extra whitespace all bypass them). That fragility is unfixable by adding more rules - which is what the [sandbox](#the-real-boundary-sandboxing) is for.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Short version: [open an issue](https://github.com/chuckreynolds/claude-secret-guardrails/issues/new/choose). If you change the deny rules, update the README snippet, `settings-snippet.json`, and `.claude/settings.json` together - all three must stay identical.

## License

[MIT](LICENSE).

---

Using Grok as well? There is a sibling starter: [grok-secret-guardrails](https://github.com/chuckreynolds/grok-secret-guardrails). The file inventory is similar; the rule dialect is not interchangeable.

_The `~/.claude/rules/preferences.md` idea is from [Tips for safer Claude coding](https://anatolinicolae.com/tips-for-safer-claude-coding/) by Anatoli Nicolae._
