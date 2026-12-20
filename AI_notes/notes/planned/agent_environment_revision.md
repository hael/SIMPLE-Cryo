# Revision of the agent environment after "Rethinking Claude Code best practices"

A plan, worked in sessions with the maintainer, not an unattended run. Steps 2 to 6 are written, and carried to
XEMA and mlx-fortran (section 8); steps 1 and 7 are the maintainer's.

## 1. The source

Lydia Hallie, "Rethinking Claude Code best practices", claude.dev, 2026-12-16, read in full on 2026-12-20. Its
claim: with models that run for hours, the practice moves from the prompt to the setup. Wherever a person leaves
the loop, the model, the harness or the environment takes over. Four parts:

| Part | Before | Now |
|---|---|---|
| Steering | pushing the model in `CLAUDE.md` | fewer instructions, each with its reason; a rule that has to hold is a deny rule, a hook or a CI check |
| Approving | approving each command | auto mode, deny rules for what cannot be undone, a sandbox, cloud sessions |
| Checking | reading each change | acceptance tests first, a `verify` skill, a Stop hook, CI on every pull request, a fresh reviewer with `REVIEW.md` |
| Orchestrating | starting each session | one session starting the others (Projects, in beta), schedules |

Fourteen of its statements were compared with the Claude Code documentation the same day (memory, skills, hooks,
permissions, auto-mode configuration, review customisation, Projects, cloud environments). None disagreed. Its
figures on people and auto mode catching a planted command (14 % and 89 %) are the article's own and were not
checked.

## 2. What SIMPLE has (measured 2026-12-20, Claude Code 2.1.353, master `996868fcb` with an uncommitted tree)

- One instruction file: `AGENTS.md`, 269 lines and 19.0 kB, loaded in every session. The documentation's target
  is under 200 lines per file.
- 62 folder `CLAUDE.md` files that import a guide when a file of the folder is first read. The first read under
  `src/` loads the Fortran policy and `simple-modern-fortran` (19.6 kB); a folder of `src/main` adds its skill
  (1.3 to 12.7 kB).
- 43 skills, 296 kB of text. Their descriptions sum to 20.4 kB (median 490 characters, longest 870) and are
  listed in every session. The listing's budget is 1 % of the model's context window, and descriptions are
  dropped beginning with the skills invoked least.
- No word in capitals for emphasis in `AGENTS.md`, the shared texts or any skill, and no "think hard".
- `.claude/settings.json`: 24 allow rules, 12 deny rules (push and eleven Git verbs). No hooks, no subagents,
  no `REVIEW.md`, no `CODEOWNERS`.
- The user's own settings: an `autoMode.environment` of 24 entries without `"$defaults"`; no deny rules, no
  sandbox.
- The static gate, `scripts/check_tree.sh`: 14.1 s on the Mac, passing on today's tree. It runs on every push
  and pull request. Compilation and tests run on pushes to master and nightly, not on pull requests.
- Unattended runs go through `arun` on the maintainer's Linux boxes
  (`AI_notes/guides/how2run_autonomous_agents.md`): a private copy, a file fence per phase, no commit, a diff per
  phase.
- Eight authors in the last 300 commits; the maintainer wrote 233 of them. Work lands by push to master.

## 3. The article's points against SIMPLE

| # | The article | Here | Verdict |
|---|---|---|---|
| 1 | Audit the instructions with `/doctor prompt-audit`, again at every model change | never run | do (step 1) |
| 2 | No description of the code: Claude reads it and the text ages | "Structure" in `AGENTS.md`, 25 lines, is a tour of the folders | cut (step 5) |
| 3 | What a tool checks is not also written as a rule | "Fortran conventions" repeats the policy that `src/CLAUDE.md` loads; seven of its bullets have a check | cut (step 5) |
| 4 | A rule carries its reason, which also says where it stops | the reasons are in the register, seldom in the rule | add to the rules a reader has to judge (step 5) |
| 5 | A procedure belongs in a skill | "Building and testing" mixes rules and the steps of a build | split (step 3) |
| 6 | A rule that has to hold is a deny rule, a hook or a check | done for Git; open for six rules (section 4) | do (steps 4 and 6) |
| 7 | Remove old allow rules: a narrow one is decided before the classifier sees the command | `find`, `cat`, `cmake` and `make` are allowed with any arguments | prune (step 6) |
| 8 | Keep `"$defaults"` in every `autoMode` list | missing from `environment` | maintainer (step 1) |
| 9 | Deny reading files that hold secrets | none in the checkout: ignored are build trees, `.deps/`, caches and `settings.local.json`; the keys in `~/.ssh` are not denied | maintainer (step 1) |
| 10 | Deny what cannot be undone | present; gaps: `git -C <dir> <verb>` for eleven verbs, `gh pr merge` | do (step 6) |
| 11 | Sandbox for shell commands | off; the Linux gate uses ssh, and whether the MLX suites reach the GPU inside it is unknown | one trial session (step 7) |
| 12 | Long sessions in the cloud | `arun` does this on our boxes; the cloud has no GPU, 4 cores and 16 GB, and delivers by push and pull request | not now (section 6) |
| 13 | Acceptance tests before the code | already a rule (a check shown to fail without its fix; floors frozen before a run; `test=identity`) | nothing to do |
| 14 | A `verify` skill, followed before every commit | absent; a project skill of that name replaces the bundled one | write (step 3) |
| 15 | The checks in a Stop hook | absent; the static gate fits in 14 s | write (step 4) |
| 16 | The same CI on every pull request; `CODEOWNERS`; branch rules | static gate only; no owners, no rules | with section 6 |
| 17 | A fresh reviewer and a `REVIEW.md` | absent; `/code-review` reads it locally since 2.1.333 | write (step 2) |
| 18 | Recurring findings become checks | already a rule, with a ledger | nothing to do |
| 19 | Projects, Claude Ship, scheduled tasks | need the cloud and pull requests; Ship needs a Team plan | with section 6 |

## 4. The rules that have to hold, and what would hold them

| Rule in `AGENTS.md` | Held today by | Proposed |
|---|---|---|
| Never `stash`, `checkout`, `reset` and the other verbs; never push | deny rules | the same verbs after `git -C <dir>`; `gh pr merge`, `gh api *merge*` |
| Add paths by name, never `-A` or a wildcard | the text | deny `git add -A`, `git add --all`, `git add .`, `git commit -a` |
| Write no attribution line | the text, against a harness that asks for one | the attribution setting of `.claude/settings.json` |
| A generated file is never edited; edit `AGENTS.md`, never the files that point to it | the text; `instructions` and `house_copy` for the shared texts | deny `Edit` on the root `CLAUDE.md`, `.github/copilot-instructions.md`, `AI_notes/specification/fortran-indexes/**`, `scripts/house/MANIFEST` and the generated sources. Generators write through the shell and are not affected. |
| Run the formatter on every Fortran file touched | `decl_layout` in the gate, when the gate is run | the Stop hook |
| Run the static gate before handing over | the text | the Stop hook |
| A ledger count may only fall | the text | deny `Edit` on `scripts/house_ledger.txt`; `check.py --lower` writes it |

The rest stays text, because a reader has to judge it: ownership, layering, when to commit, what counts as a
measured gain, what may be claimed.

## 5. Steps

Each step leaves its change unstaged and ends with `scripts/check_tree.sh` passing.

1. **The maintainer's own session, ten minutes.** `/doctor prompt-audit` (it covers `AGENTS.md`, the `CLAUDE.md`
   files and the skills, and changes nothing by itself); `/context` in a fresh session after reading one file of
   `src/main/pftc`; `/permissions`, the list of recently blocked calls; `claude auto-mode critique`. In
   `~/.claude/settings.json`: `"$defaults"` first in `autoMode.environment`, and deny rules `Read(~/.ssh/**)`
   and `Read(~/.aws/**)`. Exit: the audit's proposals and the two context figures are entered in section 8.
2. **`REVIEW.md` at the root.** What failure means here: a result that is wrong and looks right (a changed
   number without a changed test, even and odd halves that see each other, a part that writes the project, a
   restart that reads a stale file). A finding names a file and a line. Generated files and what the static gate
   checks are skipped. At most five nits. Exit: `/code-review` on the unstaged tree in a fresh session quotes
   it. From then on a run's diff is reviewed by a session that did not write it.
3. **Skill `verify`** in `.github/skills/verify/`, the steps taken out of "Building and testing": the incremental
   build, running from `build/production` or after `make install`, the area's `simple_test_exec test=unit_<area>`,
   the fast gate, one run of a changed command on its smallest fixture, and what the Mac cannot show. The rules of
   that section stay in `AGENTS.md`. Exit: `guide_imports` accepts the skill; in a fresh session `/verify` follows
   it on a one-line change.
4. **Stop hook** `.claude/hooks/on-stop.sh`, registered in `.claude/settings.json` with a timeout of 120 s. The
   same script, registered for SessionStart, remembers the tree the session found; at the end of a turn it does
   nothing while the tree is the one it last judged. Otherwise it runs `scripts/check_tree.sh`; on a failure it
   returns status 2 with the last lines, at most three times per session and never twice for the same findings,
   and then lets the session end with a message to the maintainer. Its text says that a failure in a file the
   session did not touch is reported, not repaired: the maintainer edits in the same tree. No hook per edit: `decl_layout` is in the gate, and a check
   after each of several edits to one file would interrupt them. Exit: a planted `use` without `only` sends the
   session back; without the plant it ends.
5. **`AGENTS.md` under 200 lines.** "Structure" keeps what the code does not show (which executables exist only
   with `BUILD_TESTS=ON`, where master work goes, the old names) and points to the generated map. "Fortran
   conventions" shrinks to the pointer and the rules without a check. The rules of "Working rules" and "Version
   control" that a reader has to judge get a clause with the reason, taken from the register. The shared passages
   change in `scripts/house/agents_blocks.md`, are stamped and copied to XEMA and mlx-fortran; the register's
   section 10 records what was adopted. Exit: `instructions` and `house_copy` pass in the three repositories;
   the line count and the `/context` figure are in section 8.
6. **`.claude/settings.json`, last and in one edit, by the maintainer or on his word.** Out: the allow rules for
   `find`, `cat`, `cmake` and `make` with any arguments. In: the rules of section 4 and deny `Edit` on
   `.claude/hooks/**` and `.claude/settings*.json`. Exit: in a fresh session each new deny rule stops one planted
   call, and a build with the fast gate runs without a prompt.
7. **Sandbox, one trial session** started with
   `--settings '{"sandbox": {"enabled": true, "allowUnsandboxedCommands": false}}'`: the incremental build, the
   fast gate, one MLX suite, the Linux gate over ssh. Adopted in the user's settings only if the first three
   pass; the result is entered in section 8 either way.

## 6. Decisions for the maintainer

1. **Cloud sessions, Projects, `CODEOWNERS` and branch rules** all rest on a session that commits, pushes a
   branch and opens a pull request. The rules say the opposite (an agent never pushes, an unattended run never
   commits), the deny rule on push would travel into a cloud session, and Project threads load no deny rules or
   hooks at all. Recommended: not now. `arun` already gives the unattended run with a fence and a diff to read,
   on machines with the GPUs. A later trial would be limited to work the static gate can judge (documents,
   checks, skills) and would need, first, a protected master, the compile and fast-gate jobs on pull requests,
   and a changed "Version control" passage in three repositories.
2. **Shorter skill descriptions.** If `/context` shows the listing near its budget, the folder guides' descriptions
   shrink to one line each: the folder imports and the routing in `AGENTS.md` already lead to them. Decided on
   the figure of step 1, since the descriptions also serve Copilot and Codex.
3. **`REVIEW.md` and the Stop hook as shared files** of the three repositories, in `scripts/house/`, once they
   have worked here.

## 7. Not checked

- The prompt audit itself: it is a command of the interactive session.
- The branch rules of the repository on GitHub, and whether it is public.
- Whether `Bash(git stash *)` also stops a bare `git stash`: step 6 tests it.
- The name of the attribution key in the settings of 2.1.353.
- What the Stop hook does to a run of `arun`: under `claude -p` the folder counts as trusted and the hooks of
  the project settings run, so each phase's session meets the gate when it ends. Not tried on a box.
- Whether Copilot and Codex read a skill named `verify` in `.github/skills/`.

## 8. Results

Step 1: open.

Steps 2 to 4, 2026-12-20:

- `REVIEW.md` at the root, with the four headings of the documentation's own example. Its exit is open: no
  fresh session has run `/code-review` against it yet.
- The skill `verify` in `.github/skills/verify/`, named in the skill list of `AGENTS.md`. Claude Code lists it
  as a project skill through the `.claude/skills` link. Checked while writing it: `unit_parallel` fails four
  environment assertions without `SIMPLE_PATH` and `SIMPLE_QSYS=local` and passes with them, and leaves its run
  directory where it was started. "Building and testing" in `AGENTS.md` is unchanged: its first part is a shared
  passage, so the steps leave it in step 5. Open: `/verify` followed in a fresh session, and the fresh-tree build
  the skill names, which was not run.
- The hook, its registration for SessionStart and Stop, and `scripts/tests/test_stop_hook.py` (seven cases with a
  stand-in gate in a disposable checkout, two seconds), run by the static gate. The test fails on two planted
  defects (four returns instead of three; a resumed session that overwrites its baseline). Against the real gate,
  driven by hand: an unchanged tree ends in 0.13 s without a gate run; a planted module with a `use` without
  `only` returns status 2 with the findings of `use_only`, `visibility` and `import_tiers`; with the plant
  removed the hook ends without running the gate again. Open: the same seen in a fresh interactive session.

Step 5, 2026-12-20, in the three repositories:

- `AGENTS.md` from 271 lines and 19.2 kB to 198 lines and 13.7 kB. Out of SIMPLE's own passages: the tour of the
  folders (the skill `simple-architecture` and the generated map hold it), the list of skills beside their
  routing, the build steps (the skill `verify`), the two commands that regenerate the map (`AI_notes/README.md`),
  the note on `fortls` (`docs/guides/set_up_claude_code.md`), and three sentences a shared passage or a policy
  already says.
- Three shared passages are shorter in `scripts/house/agents_blocks.md`: "Fortran conventions" names what the
  static gate holds and lists only the rules no check holds; the paragraph on the two documentation areas lost
  its folder detail; "Working rules" lost the bullet that "Before editing" already states. Stamped, copied to
  XEMA and mlx-fortran and written into their `AGENTS.md` (251 and 237 lines; their own passages are untouched).
  `scripts/check_tree.sh` passes in the three.
- Not done: the reason clauses on the rules a reader has to judge. Each costs a line, and the reasons are in the
  register, which `AGENTS.md` now names for that purpose. No check holds the line count.

The three repositories, 2026-12-20 (the maintainer: one set for the three, agents may commit, he decides what is
pushed, and a commit that needs his reading says so):

- What a session meets is in `scripts/house/` and so the same in the three: the Stop hook (`on_stop.sh`, moved
  from `.claude/hooks/`; mlx-fortran's own `stop_gate.sh` is retired for it), `push_review.py` with its text and
  its two git hooks, and the check `agent_env`. The check holds `.claude/settings.json` to the shared hooks, 85
  deny rules (86 in a copy, where the shared folder is closed to edits) and an empty attribution, refuses an
  allow rule that lets `find`, `make`, `cmake`, `git`, a shell or an interpreter run with any arguments, and
  asks for `REVIEW.md` with its section "Read before pushing" and for the skill `verify`. Its `--write` puts
  the settings in place. This is step 6.
- The deny rules are 18 Git verbs in four forms each (plain, after `--no-optional-locks`, and after `-C <dir>`
  with and without arguments), staging by wildcard, a merge through `gh`, and edits of the files a generator or
  the master copy writes. XEMA no longer denies `git add` and `git commit`, nor `fetch`, `branch`, `tag`,
  `worktree`, `submodule`, `apply` and `am`; SIMPLE and mlx-fortran now deny `pull`, `mv`, `rm`, `config`,
  `remote`, `update-ref` and `gc` as well. Seen live in SIMPLE: `git config --get core.hooksPath` is refused,
  and Claude Code stopped asking for an attribution line once the setting was written.
- The Review-before-push line: a commit an agent makes ends with `Review-before-push: none` or with what the
  maintainer has to read before pushing and why. `scripts/house/push_review.md` says what counts, the shared
  "Version control" passage states the rule, and each `REVIEW.md` says what it means in its repository.
  `push_review.py list` shows the marks of the commits no remote has. With `git config core.hooksPath
  scripts/house/githooks`, set once per clone by the person who pushes, the first push of marked commits stops
  and lists them, and a commit made under Claude Code without the line is refused.
  `scripts/tests/test_push_review.py` (seven cases with a disposable checkout and remote) fails on three planted
  defects; the hook's test moved with it. The static gate takes 21 s on the Mac with both.
- `docs/guides/set_up_claude_code.md` has the marks and the install for the person who pushes. Setting
  `core.hooksPath` turns the hooks in `.git/hooks/` off, so `push_review.md` also gives the line by which a
  hook kept there calls the script.
- XEMA: `REVIEW.md` (58 lines) and the skill `verify` (84 lines) of its own, and `AGENTS.md` from 251 to 191
  lines: the tour of the tree, the list of skills beside their routing and what a skill or a policy already holds
  are out of its own passages, and their emphasis in capitals and bold is plain sentences now. Its 39 deny rules
  are replaced by the shared 86, and `Bash(find:*)` left its allow list. Its developer guide has the mark and the
  install, its history an entry. The skill first said that a subcommand `agent_cycle.sh` refuses (six of the
  eighteen) is verified by its in-process test in `unit_cli`, which no XEMA document states; it now says that the
  tests are all there is and that the report names the subcommand as not run.
- mlx-fortran: `REVIEW.md` (56 lines) and the skill `verify` (80 lines) of its own, and `AGENTS.md` from 237 to
  192 lines. Its `.claude/hooks/stop_gate.sh` is retired for the shared hook, its rule `scriptargs` got an entry
  for the hook's `CLAUDE_PROJECT_DIR`, `docs/guides/set_up_dev.md` has the mark and the install, and its history an
  entry. `AGENTS.md`, `REVIEW.md`, a skill, an algorithm page and the release notes said that no call enters the
  library from inside an OpenMP parallel region, while section 7 of the binding contract lets the initial thread
  call there, as the guard in the source does. The maintainer: the contract is right; the five texts follow it.
- `scripts/check_tree.sh` passes in the three with all of it. Nothing was built for this: no source changed.
- Open: the hooks are not installed in any clone (`git config` is denied to a session, by the rule above).
  Nothing shows yet that the line is written without the hook: it rests on the shared passage. No fresh session
  has run `/code-review` or `/verify` in XEMA or mlx-fortran either.

