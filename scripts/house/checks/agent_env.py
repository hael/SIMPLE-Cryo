"""agent_env -- SIMPLE, XEMA and mlx-fortran give a Claude Code session one environment.

  - .claude/settings.json registers the shared hook, scripts/house/on_stop.sh, for SessionStart and Stop; holds
    every shared deny rule (the git verbs that discard, rewrite or publish work, in the forms a command takes;
    staging by wildcard; a merge through gh; edits of the files a generator or the master copy writes); allows
    no command of BROAD, which an allow rule would let through with any arguments; and writes no attribution;
  - REVIEW.md stands at the root and has the section "Read before pushing";
  - the skill `verify` exists;
  - the git hooks of scripts/house/githooks/ are executable.

scripts/house/check.py agent_env --write puts the hooks, the deny rules and the attribution setting in place,
drops the allow rules of BROAD and keeps what else the file holds.
"""
import json
import os

NAME = 'agent_env'
SUMMARY = 'the settings, hooks, deny rules, REVIEW.md and verify skill of a Claude Code session are the shared ones'
SETTINGS = '.claude/settings.json'
HOOK = 'bash "$CLAUDE_PROJECT_DIR/scripts/house/on_stop.sh"'
HOOKS = {'SessionStart': (HOOK + ' baseline', 30), 'Stop': (HOOK, 120)}
# the verbs the shared "Version control" passage keeps from an agent: they discard, rewrite or publish work
VERBS = ['push', 'pull', 'stash', 'checkout', 'switch', 'restore', 'reset', 'clean', 'merge', 'rebase', 'cherry-pick',
         'revert', 'mv', 'rm', 'config', 'remote', 'update-ref', 'gc']
# a trailing ` *` also matches the bare command, but only when it is the rule's one wildcard
FORMS = ['Bash(git %s *)', 'Bash(git --no-optional-locks %s *)', 'Bash(git -C * %s)', 'Bash(git -C * %s *)']
OTHER = ['Bash(git add -A*)', 'Bash(git add --all*)', 'Bash(git add -u*)', 'Bash(git add --update*)', 'Bash(git add .)',
         'Bash(git commit -a*)', 'Bash(git commit --all*)', 'Bash(gh pr merge *)', 'Bash(gh api *merge*)',
         'Edit(/CLAUDE.md)', 'Edit(/.github/copilot-instructions.md)', 'Edit(/scripts/house/MANIFEST)',
         'Edit(/scripts/house_ledger.txt)']
COPY = ['Edit(/scripts/house/**)']
BROAD = ['*', 'find', 'rm', 'git', 'make', 'cmake', 'sh', 'bash', 'python', 'python3', 'perl', 'sudo', 'curl', 'wget']
ATTRIBUTION = {'commit': '', 'pr': ''}
FILES = ['REVIEW.md', '.github/skills/verify/SKILL.md', 'scripts/house/on_stop.sh', 'scripts/house/push_review.py']
GITHOOKS = ['scripts/house/githooks/pre-push', 'scripts/house/githooks/commit-msg']


def deny_rules(master):
    """the shared deny rules; a copy of the shared folder is closed to edits as a whole"""
    return [form % verb for verb in VERBS for form in FORMS] + OTHER + ([] if master else COPY)


def broad(rule):
    """True for an allow rule that lets a command of BROAD run with any arguments"""
    if not (rule.startswith('Bash(') and rule.endswith(')')):
        return False
    body = rule[5:-1]
    for tail in (':*', ' *'):
        if body.endswith(tail):
            body = body[:-len(tail)]
    return body in BROAD


def hook_commands(settings, event):
    return [(h.get('command'), h.get('timeout')) for entry in settings.get('hooks', {}).get(event, [])
            for h in entry.get('hooks', []) if h.get('type') == 'command']


def problems(settings, master):
    out = []
    held = settings.get('permissions', {})
    missing = [r for r in deny_rules(master) if r not in held.get('deny', [])]
    if missing:
        out.append('%d shared deny rule(s) missing, the first %s' % (len(missing), missing[0]))
    out += ['the allow rule %s lets that command run with any arguments' % r for r in held.get('allow', []) if broad(r)]
    for event, wanted in sorted(HOOKS.items()):
        if wanted not in hook_commands(settings, event):
            out.append('no %s hook `%s`' % (event, wanted[0]))
    if settings.get('attribution') != ATTRIBUTION:
        out.append('attribution is not %s' % json.dumps(ATTRIBUTION))
    return out


def written(settings, master):
    """the settings with the shared parts in place: other keys, other deny rules and the narrow allow rules stay"""
    out = dict(settings)
    held = dict(out.get('permissions', {}))
    shared = deny_rules(master)
    held['deny'] = shared + [r for r in held.get('deny', []) if r not in shared]
    if 'allow' in held:
        held['allow'] = [r for r in held['allow'] if not broad(r)]
    out['permissions'] = held
    hooks = dict(out.get('hooks', {}))
    for event, (command, timeout) in HOOKS.items():
        hooks[event] = [{'hooks': [{'type': 'command', 'command': command, 'timeout': timeout}]}]
    out['hooks'] = hooks
    out['attribution'] = dict(ATTRIBUTION)
    return out


def selftest():
    good = written({'permissions': {'allow': ['Bash(rg:*)', 'Bash(find:*)', 'Bash(make *)'], 'deny': ['Bash(own *)']},
                    'model': 'x'}, True)
    lacking = json.loads(json.dumps(good))
    lacking['permissions']['deny'].remove('Bash(git -C * stash)')
    allowing = json.loads(json.dumps(good))
    allowing['permissions']['allow'].append('Bash(cmake:*)')
    unhooked = json.loads(json.dumps(good))
    unhooked['hooks']['Stop'][0]['hooks'][0]['command'] = 'bash .claude/hooks/on-stop.sh'
    signed = dict(good, attribution={'commit': 'Co-Authored-By: x'})
    cases = [
        ('written', problems(good, True), 0),
        ('a copy needs its own rule', problems(good, False), 1),
        ('a copy, written', problems(written(good, False), False), 0),
        ('a deny rule removed', problems(lacking, True), 1),
        ('a broad allow rule', problems(allowing, True), 1),
        ('another hook', problems(unhooked, True), 1),
        ('an attribution line', problems(signed, True), 1),
        ('nothing set', problems({}, True), 4),
    ]
    bad = [name for name, found, wanted in cases if len(found) != wanted]
    if good['permissions']['allow'] != ['Bash(rg:*)'] or good['permissions']['deny'][-1] != 'Bash(own *)' \
            or good['model'] != 'x':
        bad.append('what --write keeps')
    if [broad(r) for r in ('Bash(find:*)', 'Bash(find . -name x)', 'Bash(git log:*)', 'Bash(*)', 'Read(/x)')] != \
            [True, False, False, True, False]:
        bad.append('which allow rules are broad')
    for name in bad:
        print('agent_env: the planted case "%s" is judged wrongly' % name)
    return len(bad)


def run(ctx):
    if selftest():
        return 1
    master = getattr(ctx.profile, 'MASTER', False)
    path = os.path.join(ctx.root, SETTINGS)
    if not os.path.isfile(path):
        print('agent_env: %s is missing' % SETTINGS)
        return 2
    with open(path, encoding='utf-8') as fh:
        settings = json.load(fh)
    if ctx.args == ['--write']:
        with open(path, 'w', encoding='utf-8', newline='\n') as fh:
            fh.write(json.dumps(written(settings, master), indent=2) + '\n')
        return 0
    found = ['%s: %s' % (SETTINGS, p) for p in problems(settings, master)]
    found += ['%s: missing' % rel for rel in FILES + GITHOOKS if not os.path.isfile(os.path.join(ctx.root, rel))]
    found += ['%s: not executable, git will not run it' % rel for rel in GITHOOKS
              if os.path.isfile(os.path.join(ctx.root, rel)) and not os.access(os.path.join(ctx.root, rel), os.X_OK)]
    review = os.path.join(ctx.root, 'REVIEW.md')
    if os.path.isfile(review) and '\n## Read before pushing\n' not in open(review, encoding='utf-8').read():
        found.append('REVIEW.md: no section "Read before pushing"')
    for p in found:
        print('agent_env: ' + p)
    if found and any(p.startswith(SETTINGS) for p in found):
        print('agent_env: scripts/house/check.py agent_env --write puts the shared settings in place')
    if ctx.verbose and not found:
        print('agent_env: %d deny rules, 2 hooks, REVIEW.md and the skill verify are in place' % len(deny_rules(master)))
    return 1 if found else 0
