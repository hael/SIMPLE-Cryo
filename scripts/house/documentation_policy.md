# Documentation policy

SIMPLE, XEMA and mlx-fortran keep their documentation in two areas, split by the reader, with the same folders in
all three. The checks `doc_layout` and `human_docs` hold what reading can check.

## Two areas, by reader

- `docs/` is for people: someone who uses the code, reviews its method or starts to contribute. A page there is read
  from start to finish and written to be understood without the record.
- `AI_notes/` is the record that the agents keep for each other and for the maintainer: the rules the work follows,
  the code as built, one note per piece of work and how work is done. It is exact, holds what the code cannot say,
  and is written to be looked up by someone who knows the code.

The reader decides the area, not the subject. A method has its page for a reviewer in `docs/algorithms/` and its
design, decisions and measurements in a note in `AI_notes/notes/`. A how-to that a person follows step by step
(installing, debugging, setting up a machine) is in `docs/guides/`; one that says how agents work here is in
`AI_notes/guides/`. A page that serves both is split. A change people can see is written twice: in full in the record,
and in `docs/` as a user needs it, often one sentence. A paragraph is never copied from the record into `docs/`.

`AGENTS.md`, `CLAUDE.md` and the skills in `.github/skills/` stay where the tools look for them; the `README.md` at the
top of the repository is a page for people. Each area has a `CLAUDE.md` that imports this policy, so that it loads when
a file of the area is read.

## Value beyond the code

A page holds what the code cannot say: a contract the code does not show, the reason for a choice, a measurement and
its data, what was tried and why it failed, how work is done here. It does not restate what the code, its tests or a
check already state; a rule that a check enforces is one line that names the check.

- The order of authority: the code, its tests and the checks; then the policies (contracts in the present tense, short,
  without history); then the skills (where to look, the rules nothing reports); the notes are history.
- A living page never sends its reader to a note for how the code behaves now. Living pages are `AGENTS.md`, the
  `CLAUDE.md` files, the skills, the policies, the guides, the specification, the pages for people, code comments and
  the docstrings of scripts.
- A note is the living plan while it is in `planned/`. Moved to `completed/` or `rejected/`, it shrinks to its record:
  what was decided and why, what was measured on which data, what was rejected and the mechanism, the commits that
  carry it. The plan's text and its Progress journal go; git keeps them, and the record names the commit to restore
  them from. Where the work wrote a report, the report is that record: made to read without the plan, it moves
  alone, and the plan is deleted in the same change. A note with no decision, measurement or negative result left
  once its work is in the code is deleted.
- `.ignore` at the top of the repository lists `AI_notes/notes/completed/` and `AI_notes/notes/rejected/`, so that
  searches built on ripgrep (an agent's search tool among them) skip the history unless they are pointed at it.

## `AI_notes/`

| Entry | Holds |
| --- | --- |
| `README.md` | the map of the record, and where the pages for people are |
| `policies/` | the binding rules by subject, with an index in its `README.md` |
| `specification/` | the code as built: `architecture_principles.md` (the register of the rules the three share), the glossary, the generated code map and indexes, file formats, descriptions of behaviour |
| `notes/` | one note per piece of work (a design, a plan, an open question, an investigation, a refactoring, a report), with its review findings and validation; its `README.md` indexes the open work |
| `guides/` | how work is done here: writing and running plans for agents, timing, the repository's own workflows |
| `history/` | one file per month, newest entry first, where a repository keeps a history |

A note's folder in `notes/` is its status: `planned/` (proposed, under way, or an open question), `completed/`
(delivered or closed) or `rejected/` (given up, its record kept; not resumed without a new decision). Inside
them subfolders are free; `notes/data/` holds tables that notes cite. A note that changes status is moved with `mv`,
shrunk to its record, and every reference to it is rewritten in the same change. Dates in the record are absolute.

## `docs/`

| Entry | Holds |
| --- | --- |
| `README.md` or `index.md` | the front page: what the pages are and whom they are for |
| `algorithms/` | the method, for a reviewer who knows the field: one page per stage or estimator |
| `guides/` | doing things: installing, running, developing, contributing |
| `reference/` | one page per command or API |
| `release_notes/`, `tutorials/` | where the repository has them |
| `media/` | the sources of figures and slides; never published, not read by the checks |

The profile of a repository names further entries that its site generator needs (`DOCS_EXTRA`).

## Writing for people

- Write for one named reader per page, and say at the top who it is.
- Explain before you detail: what a thing is for, then how to use it, then the exceptions. Define a term the first
  time it appears.
- Whole sentences and ordinary words, one idea per paragraph; no telegraphic fragments, stacked parentheses or
  semicolon chains.
- Show the command that does the common thing; the full list of options is the program's help or the reference.
- Describe what the code does now: no dates, status, plans, campaign measurements, run numbers, verification banners,
  section signs, or names and paths of the record. Where a page needs the record, it says in one sentence that the
  maintainers' record is in the `AI_notes` folder.
- A page grows by rewriting: when behaviour changes, rewrite the paragraph it changes so that it still reads as one
  text.

## Checks

- `doc_layout`: the top of `AI_notes/`, of `AI_notes/notes/` and of `docs/` holds only the entries above (and the
  profile's), the landing pages and both `CLAUDE.md` files exist and import this policy, and no `doc/` folder is
  left at the top of the repository. In `completed/` and `rejected/` no report (`<work>_report.md`) has its plan
  (`<work>.md`) beside it; the ledger holds the pairs older than that rule (`report_record`).
- `human_docs`: a page under `docs/` (outside `media/`) carries none of the record's labels (a section sign, a path
  into the record or a record's folder name, a date outside the release notes, a verification banner, `TODO`), and
  every relative link of it resolves.
