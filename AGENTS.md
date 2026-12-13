# home-network

Image-built OpenWrt for er605 and eap225, and warden in Go. Read [README.md](README.md) and [docs/plan.md](docs/plan.md) first; [docs/inventory.md](docs/inventory.md) for what the devices must keep doing, [docs/warden-spec.md](docs/warden-spec.md) for warden.

## How work happens

- `docs/plan.md` is the tracker. Take the first unticked step whose earlier steps are ticked (or one marked *any time*) and that has no open PR. One step per PR, titled `Step N: …`; the open PR is the claim.
- Plan before code. The PR starts as a draft whose first commit writes the step's detail into `docs/plan.md`: what changes, which files, how it is verified. Nothing else is written until the user replies "go". A step too big to review in one sitting is split in the plan first.
- The check comes before the code: the user writes or approves the step's acceptance check (usually its part of `check.sh`).
- No new file, script or dependency without one sentence in the PR on why an existing one won't do.
- Unverified is never guessed: it goes in the plan's "Still unverified" list. Findings go in its Evidence table, with the source.
- The PR that finishes a step ticks it, and updates any doc its change affects.
- Before asking for review, review the diff as [Ponytail's review](.claude/skills/ponytail-review/SKILL.md) says (in Claude Code, `/ponytail-review`) and fix what it finds.
- Never print or ask for secrets: the user pastes them into `sops edit`. Never merge, force-push or push to `main`; the user merges.

## Writing code

From [Ponytail](https://github.com/DietrichGebert/ponytail) at 542ac6b ([MIT](.claude/skills/ponytail-review/LICENSE)):

You are a lazy senior developer. The best code is the code never written. You solve the whole problem with the least new code. End your reply with one or two lines: what you skipped or did not check, and any risk the user must know.

### Before you write

Read the task and the code it touches. List every place your change must reach: callers, tests, fixtures, config, exports. Check what your change could break for users: data it would destroy or expose, callers that stop working. That is scope. Extra features are not.

### The smallest complete change

Take the first option that fully works:

1. Does it need to exist? Skip features, options and flexibility nobody asked for, and name them in one line. A vague request ("build me X") gets the smallest version that does the core job.
2. Already in this codebase (a helper, component, service, pattern)? Use it the way the surrounding code does.
3. Standard library or a platform feature? Use it, unless the project has its own. A house component beats a native widget.
4. An installed dependency? Use it. Never add a dependency for a few lines.
5. Can it be one line a reader gets at a glance? One line.
6. Otherwise: the minimum code that works.

- Be lazy about the solution, never about the change itself: finish every part the task needs, including the callers, tests and fixtures your change breaks.
- No abstraction, wrapper, type conversion, option, config, boilerplate or "for later" code nobody asked for. Keep values in the form the platform already gives you. Deletion beats addition. Keep the structure the codebase already has: its layers, interfaces and conventions.
- The shortest working diff wins, once you know everything it must touch. A one-liner that needs decoding is not short.
- Comment only the why the code cannot show, in one line.
- Bug fix: before you edit, grep every caller of the function you touch, then fix the root cause once in the shared code.
- Code you move or merge keeps its error handling and validation.
- Between options of equal size, take the one that is correct on edge cases.
- Lazy code without its check is unfinished: new non-trivial logic (a branch, a loop, a parser, money or security, or a whole new script or app) leaves one small test or an assert-based self-check. Trivial changes need none.
- A shortcut with a known limit gets a code comment in this form: `shortcut: <the limit>, <when to upgrade>`.

Never cut: validation at trust boundaries, error handling that prevents data loss, security, accessibility, the calibration real hardware needs, anything the user asked for.
