#!/usr/bin/env python3
"""Write the command reference of the documentation site from the program registry.

    scripts/command_reference.py [--registry FILE]            write the pages
    scripts/command_reference.py [--registry FILE] --check    exit 1 when a page differs from the registry, or a help
                                                              text states another default than the registry

Every program a user can run gets a page, docs/reference/programs/<program>.md, and a line on their landing page
(index.md there) and in the marked block of mkdocs.yml's nav:. The registry is the JSON of prg=print_ui_json, which
every build writes to <build>/production/simple_ui.json (the default: build/). The site is built where there is no
compiler, so the pages are committed; scripts/run_fast_gate.sh runs --check on the registry of the build it tests.
A page is never edited: change the program's descriptor in src/main/ui, build, and run this script. A worked example
is a page of its own, docs/reference/<program>.md, which the generated page links.

A help text needs no {default}: the interfaces print the registry's. One that holds {x} where the registry has
another value fails --check, since one of the two is wrong. An input whose help explains its default in words (it
depends on the run, or is set where scripts/default_audit.py does not look) is shown without a value.
Python 3.7, standard library only.
"""
import argparse
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REGISTRY = os.path.join('build', 'production', 'simple_ui.json')
PAGES = 'docs/reference/programs'
EXAMPLES = 'docs/reference'
MKDOCS = 'mkdocs.yml'
NAV_START = '      # programs: written by scripts/command_reference.py, do not edit'
NAV_END = '      # end of the programs'
STAMP = '<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->'
SECTIONS = (
    ('image input/output', 'Images'),
    ('file input/output', 'Files'),
    ('parameter input/output', 'Parameters'),
    ('search controls', 'Search'),
    ('filter controls', 'Filtering'),
    ('mask controls', 'Masking'),
    ('computer controls', 'Computing'),
)
EXECUTABLES = (
    ('simple_exec', 'single-particle cryo-EM, from movies to maps, and the processing beside the microscope while it '
                    'collects data (the stream programs)'),
    ('single_exec', 'nanoparticle time series, the SINGLE workflows'),
    ('simple_viewer', 'windows for looking at results and choosing among them'),
)
STREAM_CATEGORY = 'stream'  # its programs come after an executable's other programs, as in its prg=list
LEVELS = (('standard', 'Common options'), ('advanced', 'Advanced options'), ('developer', 'Developer options'))
UNITS = {'Angstroms': 'Å', 'Angstroms^2': 'Å²', 'e/Angstrom^2': 'e⁻/Å²'}
VALUES = {'num': 'number', 'int': 'number', 'float': 'number', 'file': 'file', 'dir': 'folder'}
# a table of more rows than this is split by section
SPLIT_ROWS = 12


def number(value):
    """a number as a command line takes it: 500, not 500.0"""
    return str(int(value)) if float(value).is_integer() else '%.6g' % value


def cell(text):
    """plain text as Markdown shows it, also in a table"""
    return re.sub(r'([\\`*{}\[\]|$])', r'\\\1', ' '.join(text.split())).replace('<', '&lt;').replace('>', '&gt;')


def sentence(text):
    text = text.strip()
    return text if not text or text[-1] in '.!?' else text + '.'


def stated_default(entry):
    """the default x of a help text that holds {x}, None without one"""
    found = re.findall(r'\{([^{}]*)\}', entry['help'])
    return found[-1].strip() if found else None


def shown_default(entry):
    """the registry's default as text, None without one"""
    if not entry['has_default'] or entry.get('default') in ('', None):
        return None
    value = entry['default']
    return number(value) if isinstance(value, (int, float)) and not isinstance(value, bool) else str(value)


def conflict(entry):
    """does the help text state another default than the registry"""
    stated = stated_default(entry)
    if stated is None or not entry['has_default'] or entry['required']:
        return False
    shown = shown_default(entry) or ''
    leading = re.match(r'[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?', stated)
    try:
        return float(leading.group(0) if leading else stated) != float(shown)
    except ValueError:
        return stated.lower() != shown.lower()


def describe(entry):
    """what an input is: its label and help without the choices and default, which are said on their own"""
    text = re.sub(r'\s*\{[^{}]*\}[\s.]*$', '', ' '.join(entry['help'].split()))
    options = entry['options']
    if options:
        text = re.sub(r'\s*\([^()]*\|[^()]*\)(?:\{[^{}]*\})?', '', text)
    label = entry['label'].strip()
    if not text:
        text = label
    elif not text.lower().startswith(label.lower().rstrip('.')):
        text = sentence(label) + ' ' + text[0].upper() + text[1:]
    parts = [cell(sentence(text))]
    if options:
        names = ['`%s`' % o for o in options]
        parts.append('One of %s.' % ', '.join(names) if len(names) > 2 else ' or '.join(names) + '.')
    if 'activation' in entry:
        act = entry['activation']
        parts.append('Used with %s.' % ' or '.join('`%s=%s`' % (act['key'], v) for v in act['equals_any']))
    return ' '.join(parts)


def told_in_words(entry):
    """does the help text explain the default in a sentence ("by default the mask diameter / 12")"""
    return re.search(r'\bdefault', re.sub(r'\{[^{}]*\}', '', entry['help']), re.I) is not None


def default_cell(entry):
    shown = None if told_in_words(entry) else shown_default(entry)
    if shown is None:
        return '—'
    unit = entry.get('units')
    return '`%s`' % shown.replace('|', '\\|') + (' ' + UNITS.get(unit, unit) if unit else '')


def table(entries, defaults):
    lines = ['| Input | Default | Description |', '| --- | --- | --- |'] if defaults else \
            ['| Input | Description |', '| --- | --- |']
    for e in entries:
        middle = ' %s |' % default_cell(e) if defaults else ''
        lines.append('| `%s` |%s %s |' % (e['key'], middle, describe(e)))
    return lines


def value_of(entry):
    """what stands for an input's value on the command line"""
    if entry['options'] and len(entry['options']) <= 4:
        return '<%s>' % '|'.join(entry['options'])
    return '<%s>' % VALUES.get(entry['keytype'], 'value')


def page(name, program, example):
    about = program['program']
    help_text = ' '.join(about['help'].split())
    if re.match(r'[a-z]', help_text):
        help_text = '`%s` %s' % (name, cell(help_text))
    else:
        help_text = cell(help_text)
    inputs = [(label, e) for key, label in SECTIONS for e in program[key]]
    required = [e for _, e in inputs if e['required']]
    groups = about['requirements']
    grouped = {k for g in groups for k in g['keys']}
    out = ['# ' + name, '', STAMP, '', '**%s.** %s' % (cell(about['display_name'].rstrip('.')), sentence(help_text)), '']
    if about['visibility'] == 'developer':
        out += ['This program is for developers: it is diagnostic, experimental or tied to how SIMPLE is built.', '']
    if about['requires_project']:
        out += ['It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with '
                '`projfile=`.', '']
    if example:
        out += ['For explanations and worked examples, see [%s](../%s.md).' % (name, name), '']
    command = ['%s prg=%s' % (about['executable'], name)] + ['%s=%s' % (e['key'], value_of(e)) for e in required]
    out += ['```text', ' \\\n  '.join(command), '```', '']
    if required or groups:
        out += ['## Required inputs', '']
        if required:
            out += table(required, False) + ['']
        for g in groups:
            keys = ', '.join('`%s`' % k for k in g['keys'])
            least, most = g['min_selected'], g['max_selected']
            if least == most:
                rule = 'Give exactly %d of' % least
            elif most >= len(g['keys']):
                rule = 'Give at least %d of' % least
            else:
                rule = 'Give %d to %d of' % (least, most)
            out += ['**%s.** %s %s %s.' % (cell(g['label']), cell(sentence(g['help'])), rule, keys), '']
            out += table([e for _, e in inputs if e['key'] in g['keys'] and not e['required']], False) + ['']
    if not inputs:
        out += ['It takes no inputs of its own.', '']
    for level, title in LEVELS:
        rows = [(label, e) for label, e in inputs if e['visibility'] == level and not e['required'] and e['key'] not in grouped]
        if not rows:
            continue
        out += ['## ' + title, '']
        if len(rows) <= SPLIT_ROWS:
            out += table([e for _, e in rows], True) + ['']
            continue
        for _, label in SECTIONS:
            part = [e for l, e in rows if l == label]
            if part:
                out += ['### ' + label, ''] + table(part, True) + ['']
    return '\n'.join(out).rstrip() + '\n'


def catalogue(registry):
    """[(executable, what it is for, [(category, [program names])])] in the order of the interface"""
    out = []
    known = [e for e, _ in EXECUTABLES]
    other = sorted({p['program']['executable'] for p in registry.values()} - set(known))
    if other:
        raise SystemExit('command_reference: no description of the executable(s) %s' % ', '.join(other))
    for executable, purpose in EXECUTABLES:
        found = {}
        for name, p in registry.items():
            about = p['program']
            if about['executable'] == executable:
                key = (about['category'] == STREAM_CATEGORY, about['category_order'], about['category_display_name'])
                found.setdefault(key, []).append(name)
        if found:
            out.append((executable, purpose, [(k[2], sorted(found[k], key=str.lower)) for k in sorted(found)]))
    return out


def landing(registry):
    out = ['# Programs', '', STAMP, '',
           'Every program of SIMPLE and SINGLE, with what it does. Look here for the inputs of a program you already '
           'know you need. To find out which programs to run, and in what order, start with the '
           '[guides](../../guides/index.md).', '',
           'A program is run by its executable, with its name and its inputs written as `key=value` in any order:', '',
           '```text', 'simple_exec prg=<program> key1=value1 key2=value2', '```', '',
           'Adding `usage=yes` prints the inputs of a program in the terminal.', '',
           'A page lists the required inputs first, then the options from the common ones to those for developers. A '
           'dash in the column of defaults means that no default is given here: the option is off, or the description '
           'says how the value is chosen. For a size, a count or a resolution limit, a default of `0` usually means '
           'that the value is not set. Some programs choose a value of their own for an input that is not given, so '
           'give an input explicitly when its value matters.', '']
    for executable, purpose, categories in catalogue(registry):
        out += ['## ' + executable, '', purpose[0].upper() + purpose[1:] + '.', '']
        for category, names in categories:
            out += ['### ' + category, '', '| Program | What it does |', '| --- | --- |']
            for n in names:
                about = registry[n]['program']
                note = ' *For developers.*' if about['visibility'] == 'developer' else ''
                summary = about['summary'].strip()
                out.append('| [%s](%s.md) | %s%s |' % (n, n, cell(sentence(summary[0].upper() + summary[1:])), note))
            out.append('')
    return '\n'.join(out).rstrip() + '\n'


def nav(registry):
    out = [NAV_START, '      - Programs:', '          - reference/programs/index.md']
    for executable, _, categories in catalogue(registry):
        out.append('          - %s:' % executable)
        for category, names in categories:
            out.append('              - "%s":' % category)
            out += ['                  - %s: reference/programs/%s.md' % (n, n) for n in names]
    return '\n'.join(out + [NAV_END])


def expected(registry, root):
    """{path: text} of every file this script owns, mkdocs.yml with its block replaced among them"""
    files = {'%s/index.md' % PAGES: landing(registry)}
    for name, program in registry.items():
        example = os.path.isfile(os.path.join(root, EXAMPLES, name + '.md'))
        files['%s/%s.md' % (PAGES, name)] = page(name, program, example)
    with open(os.path.join(root, MKDOCS), encoding='utf-8') as handle:
        text = handle.read()
    if text.count(NAV_START) != 1 or text.count(NAV_END) != 1:
        raise SystemExit('command_reference: %s needs the two marks of the programs in its nav:\n%s\n%s'
                         % (MKDOCS, NAV_START, NAV_END))
    head, rest = text.split(NAV_START)
    files[MKDOCS] = head + nav(registry) + rest.split(NAV_END)[1]
    return files


def differences(files, root):
    """the files that are missing, differ or belong to no program"""
    out = []
    for path in sorted(files):
        full = os.path.join(root, path)
        if not os.path.isfile(full):
            out.append((path, 'missing'))
            continue
        with open(full, encoding='utf-8') as handle:
            if handle.read() != files[path]:
                out.append((path, 'differs from the registry'))
    folder = os.path.join(root, PAGES)
    for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        path = '%s/%s' % (PAGES, name)
        if path not in files:
            out.append((path, 'no such program'))
    return out


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--root', default=ROOT, help='repository root')
    parser.add_argument('--registry', help='JSON of prg=print_ui_json (default: %s)' % REGISTRY)
    parser.add_argument('--check', action='store_true', help='compare, write nothing')
    args = parser.parse_args(argv)
    source = args.registry or os.path.join(args.root, REGISTRY)
    try:
        with open(source, encoding='utf-8') as handle:
            registry = json.load(handle)
    except (OSError, ValueError) as error:
        print('command_reference: cannot read the registry %s (%s); build first' % (source, error), file=sys.stderr)
        return 2
    two = ['%s %s: the help says {%s}, the registry %s' % (name, e['key'], stated_default(e), shown_default(e))
           for name in sorted(registry, key=str.lower) for key, _ in SECTIONS for e in registry[name][key] if conflict(e)]
    if two:
        print('\n'.join(two + ['command_reference: %d input(s) with two defaults; correct the one in src/main/ui, or '
                               'the one scripts/default_audit.py reads' % len(two)]), file=sys.stderr)
        return 1
    files = expected(registry, args.root)
    found = differences(files, args.root)
    if args.check:
        for path, what in found[:20]:
            print('%s: %s' % (path, what), file=sys.stderr)
        if found:
            print('command_reference: %d file(s) out of step with the programs; run scripts/command_reference.py '
                  '--registry %s' % (len(found), source), file=sys.stderr)
        return 1 if found else 0
    os.makedirs(os.path.join(args.root, PAGES), exist_ok=True)
    for path, what in found:
        full = os.path.join(args.root, path)
        if what == 'no such program':
            os.remove(full)
            continue
        with open(full, 'w', encoding='utf-8', newline='\n') as handle:
            handle.write(files[path])
    print('command_reference: %d programs, %d file(s) changed' % (len(registry), len(found)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
