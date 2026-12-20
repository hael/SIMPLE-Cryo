#!/bin/bash
# scripts/house/on_stop.sh -- the static gate before a Claude Code session ends its turn. The same in SIMPLE, XEMA
# and mlx-fortran; .claude/settings.json registers it (check agent_env).
#
#     on_stop.sh baseline    SessionStart: remember the tree the session found
#     on_stop.sh             Stop: run scripts/check_tree.sh when the tree differs from the one last judged
#
# Both read the hook's JSON on standard input, for the session's id. Status of the Stop form:
#   0  the session may end: nothing changed, the gate passed, the gate could not run, or the session was let go
#   2  the gate failed: Claude Code keeps the session going and shows it standard error
#   1  the hook itself failed: the user is told and the session ends
# A session is sent back at most MAX_RETURNS times, and never twice for the same findings: the tree also holds
# the maintainer's own edits, which a session has to report and not repair.
set -u
MAX_RETURNS=3
KEEP_DAYS=7

input=$(cat)
root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
cd "$root" || { echo "on_stop: no project folder $root" >&2; exit 1; }

session=$(printf '%s' "$input" | tr -d '\n' | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | tr -cd 'A-Za-z0-9_-')
dir="${TMPDIR:-/tmp}/house-stop-hook"
mkdir -p "$dir" || { echo "on_stop: cannot write $dir" >&2; exit 1; }
find "$dir" -type f -mtime +"$KEEP_DAYS" -exec rm -f {} + 2> /dev/null
state="$dir/${session:-nosession}"

# the commit, the changes to tracked files and the content of the untracked ones; empty outside a git checkout
fingerprint() {
    git --no-optional-locks rev-parse --is-inside-work-tree > /dev/null 2>&1 || return 0
    {
        git --no-optional-locks rev-parse HEAD
        git --no-optional-locks diff HEAD
        git --no-optional-locks ls-files --others --exclude-standard -z |
            while IFS= read -r -d '' f; do cksum "$f"; done
    } 2> /dev/null | cksum
}

now=$(fingerprint)

if [ "${1:-}" = baseline ]; then
    # a resumed or compacted session keeps what it has
    [ -f "$state.judged" ] || echo "$now" > "$state.judged"
    exit 0
fi

if [ -n "$now" ] && [ -f "$state.judged" ] && [ "$now" = "$(cat "$state.judged")" ]; then
    exit 0
fi

log=$(mktemp "$dir/gate.XXXXXX") || exit 1
trap 'rm -f "$log"' EXIT
bash scripts/check_tree.sh > "$log" 2>&1 < /dev/null
status=$?

if [ "$status" -eq 0 ]; then
    echo "$now" > "$state.judged"
    rm -f "$state.returns" "$state.findings"
    exit 0
fi
if [ "$status" -ne 1 ]; then
    echo "$now" > "$state.judged"
    echo '{"systemMessage": "The static gate could not run here (scripts/check_tree.sh): this change is not checked."}'
    exit 0
fi

findings=$(cksum < "$log")
returns=$(cat "$state.returns" 2> /dev/null || echo 0)
if [ "$findings" = "$(cat "$state.findings" 2> /dev/null)" ] || [ "$returns" -ge "$MAX_RETURNS" ]; then
    echo "$now" > "$state.judged"
    echo '{"systemMessage": "The static gate still fails (scripts/check_tree.sh); the session was not sent back again."}'
    exit 0
fi
echo "$findings" > "$state.findings"
echo $((returns + 1)) > "$state.returns"

{
    echo "scripts/check_tree.sh failed:"
    tail -n 60 "$log" | tail -c 6000
    echo
    echo "Fix what this session's changes broke, then run scripts/check_tree.sh yourself."
    echo "A finding in a file this session did not change is the maintainer's work in progress: leave the file and"
    echo "name the finding in your reply. Do not weaken a check, raise a ledger count or edit this hook to pass."
} >&2
echo "static gate failed"
exit 2
