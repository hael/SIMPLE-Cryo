#!/usr/bin/env python3
"""Make the detailed and compact solve3D timing figures, with PDF, PNG and CSV output.

Example:
  plot_solve3d_timings.py bench/embb manuscript/embb --name EmbB -o figures

The benchmark directory contains one subdirectory per configuration (CPU, GPU
or Blackwell, M5, optionally followed by a date as in cpu_Dec10). Each contains
the numbered runs collected by fetch_bench_dirs.sh. Supply the corresponding
system's manuscript directory, stages directory or publication_rendered folder.
Plotting needs Matplotlib, NumPy and Pillow. Keep plot_refine3d_bench.py beside this file.
"""
import argparse
import csv
import json
import math
import re
from pathlib import Path
from statistics import mean, stdev

from plot_refine3d_bench import parse_file

STEPS = {i: 'Stage ' + str(i) for i in range(1, 9)}
FINAL = 9
STEPS[FINAL] = 'Final'
STYLE = {'CPU': ('#B24317', 's', '--'), 'GPU': ('#006599', 'o', '-'), 'M5': ('#00755A', '^', ':')}
CONTEXT = ('route', 'nstates', 'first stage', 'last stage', 'searched particles', 'nsample', 'box')


def read_run(path):
    """Use only the parent's wall times. Parallel Stage 1 starts are included once."""
    records = parse_file(path, 'SOLVE3D', None, None)
    if len(records) != 1 or records[0].family != 'SOLVE3D':
        raise ValueError(f'{path}: expected one solve3D record per repeat')
    record = records[0]
    context = {key: record.context.get('solve3D ' + key) for key in CONTEXT}
    if None in context.values() or context['route'] != 'solve3D' or context['nstates'] != '1':
        raise ValueError(f'{path}: expected a single-state solve3D run with complete context')
    first, last = int(context['first stage']), int(context['last stage'])
    stages = range(first, last + 1)
    if not 1 <= first <= last <= 8:
        raise ValueError(f'{path}: unsupported stage range {first} to {last}')

    def seconds(key):
        value = record.seconds.get('solve3D ' + key)
        if value is None or not math.isfinite(value) or value < 0:
            raise ValueError(f'{path}: missing or invalid {key}')
        return value

    init = sum(seconds(k) for k in ('setup/preparation', 'starting state/frozen sets', 'add-on registration pass'))
    duration = {i: seconds(f'particle stage {i}') for i in stages}
    # The stages and their total are rounded independently to hundredths of a second.
    if abs(sum(duration.values()) - seconds('refine3D stages')) > .05:
        raise ValueError(f'{path}: particle stages disagree with the reported stage total')
    duration[FINAL] = seconds('final reconstruction')
    if min(duration.values()) <= 0:
        raise ValueError(f'{path}: incomplete stage or skipped final reconstruction')
    extra, total = seconds('epilogue/add-on report'), seconds('total time')
    residual = total - extra - init - sum(duration.values())
    if abs(residual) > max(.1, .001 * total):
        raise ValueError(f'{path}: phase times differ from total by {residual:.2f} s')
    return context, init, duration, extra, total, residual


def campaigns(root):
    found = {}
    for folder in root.iterdir():
        match = re.match(r'^(cpu|gpu|blackwell|m5)(?:$|[-_ ])', folder.name, re.I)
        if not match or not folder.is_dir():
            continue
        group = match[1].upper()
        if group == 'BLACKWELL':
            group = 'GPU'
        if group in found:
            raise ValueError(f'{root}: more than one {group} directory')
        found[group] = folder
    if not found:
        raise ValueError(f'{root}: expected CPU, GPU or M5 subdirectories')
    return {group: found[group] for group in STYLE if group in found}


def collect(root, repeats):
    """Return per-step means and SDs in minutes, raw rows in seconds and run counts."""
    groups, rows, counts = {}, [], {}
    reference = None
    for group, folder in campaigns(root).items():
        runs = sorted((p for p in folder.iterdir() if re.fullmatch(r'\d+_solve3D', p.name) and p.is_dir()),
                      key=lambda p: int(p.name.split('_')[0]))
        if len(runs) < 2:
            raise ValueError(f'{folder}: sample SD requires at least two runs, found {len(runs)}')
        if repeats is not None and len(runs) != repeats:
            raise ValueError(f'{folder}: expected {repeats} runs, found {len(runs)}')
        counts[group] = len(runs)
        samples = {}
        for run in runs:
            path = run / 'BENCH' / 'SOLVE3D_BENCH.txt'
            context, init, duration, extra, total, residual = read_run(path)
            if reference is None:
                reference = context
            for key in CONTEXT:
                if context[key] != reference[key]:
                    raise ValueError(f'{path}: {key} differs from the first run')
            elapsed = init
            for step, dt in duration.items():
                elapsed += dt
                samples.setdefault(step, []).append((elapsed / 60, dt / 60))
                rows.append([group, folder.name, run.name, STEPS[step]] +
                            [round(v, 2) for v in (dt, elapsed, init, extra, total, residual)])
        groups[group] = {step: tuple(stat(col) for col in zip(*pairs) for stat in (mean, stdev))
                         for step, pairs in samples.items()}
    return groups, rows, counts


def tables(prefix, groups, rows, counts):
    with Path(f'{prefix}_runs.csv').open('w', newline='') as handle:
        writer = csv.writer(handle)
        writer.writerow('configuration folder run milestone duration_s cumulative_s initialization_s epilogue_s total_s residual_s'.split())
        writer.writerows(rows)
    with Path(f'{prefix}_summary.csv').open('w', newline='') as handle:
        writer = csv.writer(handle)
        header = ['milestone'] + ['n_' + g.lower() for g in groups]
        header += [f'{g}_{metric}_{stat}_min' for metric in ('cumulative', 'duration')
                   for g in groups for stat in ('mean', 'sd')]
        compare = [g for g in groups if g != 'CPU' and 'CPU' in groups]
        writer.writerow(header + ['ratio_of_cumulative_means_cpu_over_' + g.lower() for g in compare])
        for step in next(iter(groups.values())):
            values = [series[step][k] for offset in (0, 2) for series in groups.values() for k in (offset, offset + 1)]
            values += [groups['CPU'][step][0] / groups[g][step][0] for g in compare]
            writer.writerow([STEPS[step]] + [counts[g] for g in groups] + [round(x, 5) for x in values])


def render_folder(path):
    if (path / 'render_settings.json').is_file():
        return path
    if (path / 'stages').is_dir():
        path = path / 'stages'
    choices = [p for p in path.glob('publication_rendered*') if (p / 'render_settings.json').is_file()]
    if len(choices) != 1:
        raise ValueError(f'{path}: supply the exact directory containing render_settings.json')
    return choices[0]


def load_maps(folder, steps):
    """Fit the union of all nontransparent bounds into one common frame."""
    import numpy as np
    from PIL import Image

    images, bounds = {}, []
    for step in steps:
        stem = 'rec_final_state01' if step == FINAL else f'recvol_state01_stage{step:02d}'
        path = folder / 'raw' / (stem + '_pproc.png')
        with Image.open(path) as im:
            if im.mode != 'RGBA' or not im.getbbox() or im.getchannel('A').getextrema()[0] != 0:
                raise ValueError(f'{path}: expected a nonempty transparent RGBA render')
            bounds.append(im.getchannel('A').getbbox())
            images[step] = np.array(im)
    if len({im.shape for im in images.values()}) != 1:
        raise ValueError(f'{folder}: map dimensions differ between stages')
    left, top, right, bottom = zip(*bounds)
    return images, (min(left), min(top), max(right), max(bottom))


def figures(prefix, name, groups, counts, folder, settings, device):
    import matplotlib as mpl
    mpl.use('Agg')
    from matplotlib import pyplot as plt
    from matplotlib.lines import Line2D
    from matplotlib.ticker import MaxNLocator

    mpl.rcParams.update({'font.family': 'sans-serif', 'font.sans-serif': ['Arial', 'Liberation Sans', 'DejaVu Sans'],
                         'font.size': 8, 'pdf.fonttype': 42, 'image.composite_image': False})
    steps = list(next(iter(groups.values())))
    images, (left, top, right, bottom) = load_maps(folder, steps)
    ink, soft, light = '#192839', '#42566A', '#D9E1E6'
    width = 178 / 25.4 * 72
    dx = (width - 92) / 8
    centres = {i: 65 + (i - 1) * dx for i in STEPS}
    # All layout dimensions in points. The two figures share the same stage columns.
    scale = min((dx - 4) / (right - left), 44.5 / (bottom - top))
    cx, cy = (left + right) / 2, (top + bottom) / 2

    def frame(x, y, w, h):
        return fig.add_axes([x / width, 1 - (y + h) / height, w / width, h / height])

    def label(x, y, text, size=8, color=ink, bold=False, align='center'):
        fig.text(x / width, 1 - y / height, text, fontsize=size, color=color, ha=align,
                 va='center', fontweight='bold' if bold else 'normal')

    def rule(x1, x2, y, color=light, lw=.55):
        fig.add_artist(Line2D([x1 / width, x2 / width], [1 - y / height] * 2,
                              color=color, lw=lw, solid_capstyle='butt'))

    def strip():
        for step, x in centres.items():
            label(x, 8, STEPS[step], 8.5, ink if step in images else '#8899A6', True)
            if step in images:
                a = frame(x - dx / 2, 16, dx, 48)
                a.imshow(images[step], interpolation='none', origin='upper')
                a.set_xlim(cx - .5 - dx / (2 * scale), cx - .5 + dx / (2 * scale))
                a.set_ylim(cy - .5 + 24 / scale, cy - .5 - 24 / scale)
                a.set_axis_off()
        if len(name) <= 6:
            label(20, 9, name, 9.5, bold=True)
        else:
            fig.text(11 / width, 1 - 34 / height, name, rotation=90, fontsize=8,
                     fontweight='bold', color=ink, va='center', ha='center')
        bar = settings['scale_bar_pixels'] * scale
        xbar = 20 if len(name) <= 6 else 28
        rule(xbar - bar / 2, xbar + bar / 2, 43, ink, 1.05)
        label(xbar, 50, f"{settings['scale_bar_angstrom']:g} Å", 7)
        rule(3, width - 3, 68, '#A9B9C4')

    def graph(y, h, metric, title):
        a = frame(centres[1] - dx / 2, y, 9 * dx, h)
        peak = max(v[metric] + v[metric + 1] for series in groups.values() for v in series.values())
        a.set_xlim(.5, 9.5)
        a.set_ylim(0, peak * (1.13 if metric == 0 else 1.20))
        a.set_xticks(list(STEPS))
        a.set_xticklabels([str(i) for i in range(1, 9)] + ['Final'])
        a.yaxis.set_major_locator(MaxNLocator(7 if metric == 0 else 4, steps=[1, 2, 2.5, 3, 5, 10]))
        a.set_ylabel(title, fontsize=8.4, labelpad=6, color=ink)
        a.tick_params(axis='both', length=0, pad=4, labelsize=7.5, labelcolor=soft)
        for spine in a.spines.values():
            spine.set_visible(False)
        a.set_axisbelow(True)
        a.grid(axis='y', color=light, lw=.48)
        a.axhline(0, color='#8899A6', lw=.65, clip_on=False)
        if 5 in steps:
            a.axvspan(4.55, 5.45, color='#F1F4F6', lw=0, zorder=-2)
        return a

    def save(suffix):
        fig.savefig(f'{prefix}_{suffix}.pdf', dpi=600)
        fig.savefig(f'{prefix}_{suffix}.png', dpi=300)
        plt.close(fig)

    height = 345
    fig = plt.figure(figsize=(width / 72, height / 72))
    strip()
    if len(set(counts.values())) == 1:
        sample = f'{next(iter(counts.values()))} runs per configuration'
    else:
        sample = ', '.join(f'{group} n = {n}' for group, n in counts.items())
    label(width - 4, 80, f'Mean ± SD, {sample}', 7.5, soft, align='right')
    a = graph(94, 124, 0, 'Cumulative time (min)')
    b = graph(244, 82, 2, 'Stage duration (min)')
    spacing = .7 / max(2, len(groups))
    for j, (group, series) in enumerate(groups.items()):
        color, marker, style = STYLE[group]
        pos = 7 + j * 45
        fig.add_artist(Line2D([pos / width], [1 - 80 / height], marker=marker,
                              markersize=4, color=color, markeredgewidth=0))
        label(pos + 7, 80, group, 8.2, color, True, 'left')
        cum, cum_sd, dur, dur_sd = zip(*series.values())
        offset = j - (len(groups) - 1) / 2
        x = [i + (.105 * offset if i == steps[0] else 0) for i in steps]
        a.errorbar(x, cum, yerr=cum_sd, color=color, marker=marker, ms=3.5, ls=style, lw=1.3,
                   elinewidth=.85, capsize=2.45, capthick=.85)
        bars = [i + offset * spacing for i in steps]
        b.bar(bars, dur, width=spacing * .86, color=color)
        b.errorbar(bars, dur, yerr=dur_sd, color=ink, linestyle='none', elinewidth=.7, capsize=2, capthick=.7)
        for i in (5, FINAL):
            if i not in steps:
                continue
            m, s, d, t = series[i]
            # Omit crowded labels when two configurations finish together.
            if all(abs(m - other[i][0]) > s + other[i][1] + .085 * a.get_ylim()[1]
                   for g, other in groups.items() if g != group):
                a.annotate(f'{m:.2f}', (i, m + s), xytext=(0, 5), textcoords='offset points',
                           ha='center', color=color, fontsize=7.8, fontweight='bold')
            if i == 5 and len(groups) <= 2:
                b.annotate(f'{d:.2f}', (i + offset * spacing, d + t), xytext=(0, 3),
                           textcoords='offset points', ha='center', color=color, fontsize=7.4, fontweight='bold')
    label(7, 96, 'a', 11, bold=True)
    label(7, 245, 'b', 11, bold=True)
    save('timing')

    height = 91 + 16 * len(groups)
    fig = plt.figure(figsize=(width / 72, height / 72))
    strip()
    for j, (group, series) in enumerate(groups.items()):
        color = STYLE[group][0]
        y = 80 + j * 16
        label(6, y, group, 8, color, True, 'left')
        for step, (m, s, _, _) in series.items():
            digits = 1 if m >= 100 else 2
            label(centres[step], y, f'{m:.{digits}f} ± {s:.{digits}f}', 7.15, color, step == FINAL)
    rule(3, width - 3, height - 17)
    label(4, height - 8, f'Elapsed time (min), mean ± SD, {sample}', 7.4, soft, align='left')
    label(width - 4, height - 8, device, 7.4, soft, align='right')
    save('compact')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('benchmarks', type=Path)
    parser.add_argument('renders', type=Path)
    parser.add_argument('--name', help='display name, e.g. EmbB (defaults to the render metadata)')
    parser.add_argument('--repeats', type=int, help='require exactly N runs in each group (default: use all available runs)')
    parser.add_argument('-o', '--outdir', type=Path, help='output directory (default BENCHMARKS/figures)')
    args = parser.parse_args()
    try:
        root = args.benchmarks.resolve()
        folder = render_folder(args.renders)
        settings = json.loads((folder / 'render_settings.json').read_text())
        if settings['system'].casefold() != root.name.casefold():
            raise ValueError(f"render system {settings['system']} does not match benchmark folder {root.name}")
        if not settings['shared_camera'] or not settings['shared_scale'] or not (
                settings['scale_bar_pixels'] > 0 and settings['scale_bar_angstrom'] > 0):
            raise ValueError('The renders must share one camera and a valid scale')
        groups, rows, counts = collect(root, args.repeats)
        print('Runs included: ' + ', '.join(f'{group}={n}' for group, n in counts.items()))
        devices = set()
        if 'GPU' in groups:
            for group, campaign, run, milestone, *_ in rows:
                if group != 'GPU' or milestone != 'Final':
                    continue
                path = root / campaign / run / 'BENCH' / 'RESOURCES_BENCH.txt'
                if not path.is_file():
                    continue
                devices.update(r.context['name'] for r in parse_file(path, 'RESOURCES', None, None)
                               if 'name' in r.context)
        if len(devices) > 1:
            raise ValueError(f'Multiple GPU devices in one group: {sorted(devices)}')
        outdir = args.outdir or root / 'figures'
        outdir.mkdir(parents=True, exist_ok=True)
        prefix = outdir / root.name
        figures(prefix, args.name or settings['system'], groups, counts, folder, settings,
                next(iter(devices), ''))
        tables(prefix, groups, rows, counts)
        print(f'Wrote {prefix}_timing and {prefix}_compact (PDF, PNG), plus runs and summary CSVs')
    except (OSError, KeyError, ValueError, ImportError) as error:
        parser.error(str(error))


if __name__ == '__main__':
    main()
