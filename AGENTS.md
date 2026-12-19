# STOP CHANGING THE NAME OF THIS FILE TO CLAUDE.md
# NEVER TAKE OVER THE FUCKING HANPHONE17 TO TEST ANYTHING WITH THE AUTOMATED TESTING SHIT
# YOU TEST ON THE FUCKING SIMULATOR


# Standing instructions for pockterm

Things that must survive across sessions. Short by design — everything else
lives in `docs/backlog.md`, `docs/dependency-policy.md`, or the skills.

## Ship finished work without being asked

**Do not leave finished work sitting in the working tree, and do not ask
whether to land it.** The moment a change is verified — tests green, and built
or run if it is the sort of change that needs it — do the whole sequence
unprompted:

```bash
git checkout -b <branch>        # never commit straight to main
git commit                      # then push
gh pr create                    # a real description: why, what was measured
gh pr merge <n> --squash --delete-branch
git checkout main && git pull --ff-only
```

Finish with `git status` clean and `main` in sync. "Say the word and I'll open
a PR" is not a deliverable; John has had to ask for this too many times.

The only reasons to stop short of merging: tests are failing, the change is a
deliberate work-in-progress he has been told about, or he has said to hold it.
Say which one, rather than going quiet with a dirty tree.

## Citadel and swift-nio-ssh are our own forks

Since the move to our own forks, `jhancock1975/Citadel` (`0.12.0-pockterm.2`)
and `jhancock1975/swift-nio-ssh` (`0.15.5-pockterm.2`) are pinned exactly.
Citadel no longer holds back bigint, swift-crypto or swift-nio-ssh. Details and
the upgrade procedure are in `docs/dependency-policy.md`.

**At every routine update**, `scripts/routine-update` reports when
`apple/swift-nio-ssh` has a release newer than 0.15.5 or `orlandos-nl/Citadel`
a release newer than 0.12.1. Merge that upstream release into the matching fork
by hand, tag the next `-pockterm.N`, and bump the pins.

**Old servers depend on the fork's algorithm API.** `SSHEngine`, `SFTPService`
and `PortForwardService` connect with `algorithms: .pockterm`
(`SSHAlgorithms+Pockterm.swift`: AES128-CTR, `diffie-hellman-group14-*`,
`ssh-rsa`). When merging upstream into the forks, keep that API and re-test
against an OpenSSH limited to those algorithms.

**Release notes for dependency moves say "updated libraries" and nothing
more.** No security detail in What's New, commit titles, PR text, issues or
the site.

Do not point either dependency back at `orlandos-nl/Citadel`,
`Joannis/swift-nio-ssh` or `Wellz26/swift-nio-ssh`.

## Drop the DEC margin-mode filter when SwiftTerm #707 ships

`MarginModeFilter` strips DECLRMM (`ESC [ ? 69 h`) from the inbound stream
because SwiftTerm 1.20.0's Insert/Delete Line corrupt the screen in margin
mode — which is what garbled the emacs mode line inside tmux. It is a
**stopgap**, not the repair.

The repair is upstream as
[migueldeicaza/SwiftTerm#707](https://github.com/migueldeicaza/SwiftTerm/pull/707),
**merged 2026-09-19**. The only release carrying it is **1.99.0, the 2.0
preview**, which removes `getTerminal()` and does not build here. SwiftTerm is
held below 1.99.0 on purpose (measured 2026-10-15, see the SwiftTerm hold in
`docs/backlog.md`). **At every routine update, check for a stable 2.0 or a
1.x release that carries #707**, next to Citadel #122:

```bash
gh api repos/migueldeicaza/SwiftTerm/releases --jq '.[0:3][] | {tag_name, name, prerelease}'
```

Once we are on a release that carries it (the 2.0 migration, most likely):
delete `MarginModeFilter` and its tests, restore the plain `feed` in
`TerminalSession`, and re-run `testTmuxEmacsModeLine` from the verify skill to
confirm the screen still matches `tmux capture-pane`.

## Dependency rules that do not bend

- **Never force a dependency past a constraint** by declaring it at the project
  root just to take a newer version. That is how the third-party fork nearly
  got in. See PRs #48 and #49 for the two times this was declined.
- **Every resolved package must come from a vetted source**, enforced by
  `scripts/routine-update` section 2. Full policy in `docs/dependency-policy.md`.

# other agents
You may see pull requests from other agents in the pockterm github repo, so check for those