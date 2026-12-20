# What the maintainer reads before a push

The same in SIMPLE, XEMA and mlx-fortran. An agent commits when it is asked to; a person decides what is pushed.
Between the two, the agent says which of its commits need that person's judgement, so that the one who pushes
reads those and not everything.

## The line

A commit an agent makes ends its message with one line of judgement:

    Review-before-push: none
    Review-before-push: <what to read, and why>

The line is not a summary of the change (the message is) and not a search for defects (`REVIEW.md` and
`/code-review` are). It marks a commit whose consequences reach further than its diff shows. Write the reason
for a reader who did not see the session: name the file or the decision, in one or two lines. Several lines are
allowed. Work handed over without a commit carries the same judgement in the hand-over message.

## What counts

- A boundary moved: who owns or writes some state, which layer may call which, the public interface of a module,
  a type that others extend, a new dependency between folders or on a library.
- A decision the request did not settle: a choice between designs, a default, a threshold, speed traded against
  accuracy or memory.
- What users or other programs see changed: a result, a default, a command-line key, a file format, a message
  that something parses.
- A second way to do what the code already does: a new path, an abstraction, a helper beside its owner, a copy.
- The rules changed: a check, a ledger count, a policy, a text the three repositories share, an expected value
  or a tolerance of a test, the permissions and hooks of the agent environment, build flags and targets.
- Something others may use was deleted or renamed.
- The work is not verified where it has to hold: not built, not run, not seen on a platform or a device.

`REVIEW.md` of each repository says, under "Read before pushing", what these mean there.

What does not count: formatting, comments, a fix inside one routine that comes with its test, a document that
follows the code, a generated file. Mark what you would want pointed out to you if you had to answer for the
push; a repository where every commit is marked has no marks.

## Where the marks are read

    scripts/house/push_review.py list

lists the commits no remote has yet: `READ` with the reason, `ok` for `none`, and `?` for a commit without the
line, which nobody judged (a person's commits carry none).

Two git hooks do the same without being asked. They are installed once per clone, by the person who pushes:

    git config core.hooksPath scripts/house/githooks

- `pre-push` stops the first push of a set of marked commits and lists them. The same push again goes through.
- `commit-msg` refuses a commit made under Claude Code without the line. A person's commit is not asked for one.

A clone has one hooks folder: with `core.hooksPath` set, git no longer runs what is in `.git/hooks/`. Whoever
keeps hooks of their own there leaves the setting alone and adds one line to each of them instead:

    python3 scripts/house/push_review.py pre-push "$@" || exit 1      # in .git/hooks/pre-push, before it reads stdin
    python3 scripts/house/push_review.py commit-msg "$1" || exit 1    # in .git/hooks/commit-msg
