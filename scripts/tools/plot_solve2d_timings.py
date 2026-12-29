#!/usr/bin/env python3
"""Plot matched CPU and GPU runs from scripts/bench_solve2D.sh archives.

python3 plot_solve2d_timings.py m5.csv --root benchmarks --device m5 -o figures
CSV example (one row per source, relative to --root):
dataset,particles,box_px,classes,mask_A,archive,member,arms
PfCRT,16905,300,80,160,PfCRT_M5.tar.gz,,cpu gpu

For nested packages set member to the inner archive's basename. Split campaigns
can use separate cpu and gpu rows. The legacy store experiment calls its GPU
arm new. Only paired seeds are plotted. Requires Matplotlib unless --tables-only.
"""
import argparse
import csv
import io
import math
import re
import tarfile
import tempfile
from collections import defaultdict
from pathlib import Path
from statistics import mean, median, stdev

from plot_refine3d_bench import parse_file

DEVICES = {'blackwell': ('NVIDIA RTX PRO 5000 Blackwell', '#006599', 'CUDA'),
           'm5': ('Apple M5', '#00755A', 'Metal')}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def read_package(path, member, arms):
    """Read selected text records only, without extracting any paths from tar."""
    if member:
        with tarfile.open(path) as outer:
            hits = [m for m in outer if m.isfile() and Path(m.name).name == member]
            require(len(hits) == 1, f'expected one {member} in {path}')
            data = io.BytesIO(outer.extractfile(hits[0]).read())
        archive = tarfile.open(fileobj=data)
    else:
        archive = tarfile.open(path)
    files = {}
    with archive:
        for entry in archive:
            if not entry.isfile():
                continue
            p = Path(entry.name)
            if p.name in ('runs.txt', 'machine.txt'):
                key = p.name
            elif (p.name in ('command.txt', 'solve2D.log', 'classdoc_ranked.txt',
                             'SOLVE2D_BENCH.txt', 'REFINE2D_STRATEGY_BENCH.txt')
                  or re.fullmatch(r'REFINE2D_BENCH_PART\d+.txt', p.name)):
                run = next((part for part in p.parts if re.fullmatch(r'(cpu|gpu|new)_s\d+', part)), None)
                if not run or run.split('_')[0] not in arms:
                    continue
                key = run + '/' + p.name
            else:
                continue
            require(key not in files, f'ambiguous record {key} in {path}')
            files[key] = archive.extractfile(entry).read().decode(errors='replace')
    return files


def class_stats(doc, particles):
    pairs = []
    for line in doc.splitlines():
        d = dict(re.findall(r'(\w+)=(\S+)', line))
        if 'pop' in d and float(d['pop']) > 0:
            res, pop = float(d['res']), float(d['pop'])
            require(math.isfinite(res) and res > 0 and pop.is_integer(), 'invalid class record')
            pairs.append((res, int(pop)))
    require(pairs and sum(p for _, p in pairs) == particles, 'final class populations disagree with input')
    count = 0
    for res, pop in sorted(pairs):
        count += pop
        if count * 2 >= particles:
            return len(pairs), res


def read_run(files, spec, run, wall, device, tmp):
    arm, seed = run.split('_s')
    gpu = arm != 'cpu'
    n, box, classes, mask = (int(spec[k]) for k in ('particles', 'box_px', 'classes', 'mask_A'))
    raw = {key.split('/')[1]: text for key, text in files.items() if key.startswith(run + '/')}
    log = raw['solve2D.log']
    commit = re.search(r'SIMPLE Git Commit:\s*([a-f0-9]+)', log)
    require(commit and 'SIMPLE_SOLVE2D NORMAL STOP' in log, 'missing revision or abnormal exit')
    require(f'IMAGE SIZE (pixels): {box}/' in log, 'wrong image size')
    if arm == 'new' and 'command.txt' not in raw:
        # The Tat store archive only has the launch script in the enclosing package.
        require(device == 'blackwell' and commit[1] == 'a173f0d7' and
                re.search(r'STAGE +1 LPSET .*MSKDIAM:.* +' + str(mask) + r'\.0 *$', log, re.M),
                'unverified legacy GPU run')
    else:
        expected = {f'SIMPLE_SEED={seed}', 'prg=solve2D', f'ncls={classes}', f'mskdiam={mask}',
                    'nparts=0', 'mlx=yes' if gpu else 'mlx=no'}
        require(expected.issubset(raw['command.txt'].split()), 'unexpected benchmark command')

    def records(filename):
        # Use the same BENCH reader as the solve3D figure tool.
        path = tmp / filename
        path.write_text(raw[filename])
        return parse_file(path, filename.split('_BENCH')[0], None, None)

    tag = dict(dataset=spec['dataset'], route='GPU' if gpu else 'CPU', seed=int(seed))
    populated, resolution = class_stats(raw['classdoc_ranked.txt'], n)
    require(populated <= classes, 'too many classes')
    checkpoints = records('SOLVE2D_BENCH.txt')
    phases = [s.context['solve2D phase'] for s in checkpoints]
    greedy = 'terminal_greedy' in phases
    nstage = phases.count('stage')
    require(nstage and phases == ['stage'] * nstage + ['terminal_greedy'] * greedy + ['final_cavgs'],
            'incomplete stage sequence')
    stage_numbers = [int(s.context['solve2D stage']) for s in checkpoints[:nstage]]
    require(stage_numbers == sorted(set(stage_numbers)) and
            stage_numbers[-1] == int(checkpoints[0].context['solve2D nstages']), 'invalid stage sequence')
    stages = []
    for rec, phase in zip(checkpoints, phases):
        require(int(rec.context['solve2D nclasses']) == classes and
                int(rec.context['solve2D effective particles']) == n, 'wrong class or particle count')
        label = rec.context['solve2D stage'] if phase == 'stage' else phase
        elapsed = rec.seconds['solve2D total time']
        require(math.isfinite(elapsed) and (stages[-1]['elapsed_s'] if stages else 0) < elapsed <= wall + 1,
                'inconsistent cumulative or wall time')
        stages.append(dict(**tag, milestone=label, elapsed_s=elapsed))
    stages.append(dict(**tag, milestone='End', elapsed_s=wall))

    master = records('REFINE2D_STRATEGY_BENCH.txt')
    require([r.iteration for r in master] == list(range(1, checkpoints[-2].iteration + 1)),
            'incomplete refinement passes')
    passes = [dict(**tag, pass_id=r.iteration, seconds=r.seconds['refine2D total time'],
                   parts=0, gpu_parts=0, spectra_made=0, requested_bytes=0, read_bytes=0) for r in master]
    seen = set()
    for filename in raw:
        if not filename.startswith('REFINE2D_BENCH_PART'):
            continue
        for rec in records(filename):
            pair = (rec.iteration, rec.partition)
            require(1 <= rec.iteration <= len(passes) and pair not in seen, 'invalid partition record')
            seen.add(pair)
            row = passes[rec.iteration - 1]
            context = rec.context
            route = context['match2D compute route'].split()[0]
            require(route in ('CPU', 'GPU'), 'unknown compute route')
            row['parts'] += 1
            row['gpu_parts'] += int(route == 'GPU')
            row['spectra_made'] += int(context['match2D spectra made in this pass'])
            row['requested_bytes'] += int(context['match2D buffer fill particle bytes requested'])
            row['read_bytes'] += int(context['match2D buffer fill particle bytes read'])
    for row in passes:
        require(math.isfinite(row['seconds']) and row['seconds'] >= 0, 'invalid pass time')
        expect_gpu = gpu and not (greedy and row is passes[-1])
        require(row['parts'] and row['gpu_parts'] == row['parts'] * expect_gpu,
                "missing or unexpected compute route at pass " + str(row['pass_id']))
    result = dict(**tag, device=device, revision=commit[1], particles=n, box_px=box, classes=classes,
                  mask_A=mask, passes=len(passes), wall_s=wall, populated=populated,
                  weighted_median_A=resolution, archive=spec['archive'], member=spec['member'], run=run)
    return result, stages, passes


def summarize(runs, seeds):
    require(runs and len({r['revision'] for r in runs}) == 1, 'missing runs or mixed SIMPLE revisions')
    summary = []
    for name in dict.fromkeys(r['dataset'] for r in runs):
        group = [r for r in runs if r['dataset'] == name]
        keys = ('dataset', 'device', 'model', 'revision', 'particles', 'box_px', 'classes', 'mask_A')
        row = {key: group[0][key] for key in keys}
        require(all(r[key] == v for r in group for key, v in row.items()), f'{name}: mixed configurations')
        row['seeds_per_route'] = len(seeds)
        for route in ('CPU', 'GPU'):
            arm = [r for r in group if r['route'] == route]
            require(sorted(r['seed'] for r in arm) == sorted(seeds), f'{name} {route}: missing or duplicate seeds')
            times = [r['wall_s'] for r in arm]
            row[route + '_mean_s'] = mean(times)
            row[route + '_sd_s'] = stdev(times)
            row[route + '_median_A'] = median(r['weighted_median_A'] for r in arm)
        row['speedup'] = row['CPU_mean_s'] / row['GPU_mean_s']
        summary.append(row)
    return summary


def collect(manifest, root, device, seeds):
    runs, stages, passes = [], [], []
    hosts = {}
    with manifest.open(newline='', encoding='utf-8-sig') as f, tempfile.TemporaryDirectory() as tmp:
        for spec in csv.DictReader(f):
            arms = spec['arms'].split()
            require(arms and set(arms) <= {'cpu', 'gpu', 'new'}, 'unknown benchmark arm')
            path = root / spec['archive']
            files = read_package(path, spec['member'], arms)
            machine = files.get('machine.txt', '')
            model, _, backend = DEVICES[device]
            if machine or arms != ['new'] or device != 'blackwell':
                require(model in machine and re.search(r'^\s*backend\s*:\s*' + backend, machine, re.I | re.M),
                        f'{path}: expected {model} / {backend}')
                if device == 'm5':
                    model = re.search(r'Apple M5(?: (?:Pro|Max|Ultra))?', machine)[0]
                host = machine.splitlines()[1]
                require(hosts.setdefault(spec['dataset'], host) == host, f'{path}: host mismatch for dataset')
            for line in files['runs.txt'].splitlines():
                fields = line.split()
                if not fields or not re.fullmatch(r'(cpu|gpu|new)_s\d+', fields[0]):
                    continue
                run = fields[0]
                arm, seed = run.split('_s')
                if arm not in arms or int(seed) not in seeds:
                    continue
                try:
                    wall = float(fields[2])
                    require(fields[1] == '0' and math.isfinite(wall) and wall > 0, 'failed run or invalid wall time')
                    result, milestones, iters = read_run(files, spec, run, wall, device, Path(tmp))
                except (ValueError, KeyError, IndexError, TypeError) as e:
                    raise ValueError(f'{path} {run}: {e}') from e
                result['model'] = model
                runs.append(result)
                stages.extend(milestones)
                passes.extend(iters)
    require(len({r['model'] for r in runs}) <= 1, 'mixed GPU models')
    return summarize(runs, seeds), runs, stages, passes


def write_tables(out, tables):
    for name, rows in zip(('summary', 'runs', 'stages', 'passes'), tables):
        with (out / (name + '.csv')).open('w', newline='') as f:
            writer = csv.DictWriter(f, fieldnames=list(rows[0]))
            writer.writeheader()
            writer.writerows(rows)


def figure(out, summary, stages, device):
    import matplotlib as mpl
    mpl.use('Agg')
    from matplotlib import pyplot as plt
    from matplotlib.font_manager import fontManager
    from matplotlib.lines import Line2D
    from matplotlib.ticker import MaxNLocator

    font = 'Arial' if any(f.name == 'Arial' for f in fontManager.ttflist) else 'DejaVu Sans'
    ink, muted, cpu, rule = '#192839', '#42566A', '#AD431A', '#BACAD5'
    model, gpu = summary[0]['model'], DEVICES[device][1]
    mpl.rcParams.update({'font.family': font, 'font.size': 8, 'text.color': ink, 'axes.labelcolor': muted,
                         'xtick.color': muted, 'ytick.color': muted, 'pdf.fonttype': 42, 'svg.fonttype': 'none'})
    rows = (len(summary) + 1) // 2
    w, h = 510, 28 + 148 * rows + 67 + 17 * len(summary)
    fig = plt.figure(figsize=(w / 72, h / 72))

    def label(x, y, s, size=8, color=ink, bold=False, ha='center'):
        fig.text(x / w, 1 - y / h, s, fontsize=size, ha=ha, va='center', color=color,
                 weight='bold' if bold else 'normal')

    def line(x1, x2, y, c=rule, lw=.6):
        fig.add_artist(Line2D([x1 / w, x2 / w], [1 - y / h] * 2, transform=fig.transFigure, color=c, lw=lw))

    label(8, 11, 'solve2D  /  ' + model, 10, bold=True, ha='left')
    styles = [('CPU', cpu, 's', 'white'), ('GPU', gpu, 'o', gpu)]
    handles = [Line2D([], [], color=c, marker=m, markersize=4, mfc=face, lw=1.3)
               for _, c, m, face in styles]
    fig.legend(handles, ['CPU only', 'GPU assisted'], loc='center right', ncol=2, frameon=False,
               bbox_to_anchor=(.995, 1 - 11 / h), handlelength=1.8, columnspacing=1.5)
    line(8, 502, 22, muted)
    for i, row in enumerate(summary):
        name = row['dataset']
        x, y = 40 + 248 * (i % 2), 36 + 148 * (i // 2)
        label(x - 31, y, chr(97 + i), 10, bold=True)
        label(x, y, name, 9.5, bold=True, ha='left')
        label(x + 203, y, f"{row['speedup']:.2f}× speedup", 8.5, gpu, True, 'right')
        ax = fig.add_axes([x / w, 1 - (y + 114) / h, 203 / w, 102 / h])
        points = defaultdict(list)
        for s in stages:
            if s['dataset'] == name and s['milestone'] != 'final_cavgs':
                points[s['route'], s['milestone']].append(s['elapsed_s'])
        # A stage can be skipped. Plot only milestones reached by every replicate on both routes.
        keys = {k for _, k in points if all(len(points.get((a, k), ())) == row['seeds_per_route'] for a in ('CPU', 'GPU'))}
        order = sorted(keys, key=lambda k: int(k) if k.isdigit() else (1001 if k == 'End' else 1000))
        ticks = list(range(len(order)))
        for route, c, marker, face in styles:
            vals = [points[route, k] for k in order]
            ax.errorbar(ticks, list(map(mean, vals)), yerr=list(map(stdev, vals)), color=c,
                        marker=marker, ms=3.4, lw=1.35, mfc=face, mew=.85, elinewidth=.8, capsize=1.7)
        ax.set_xlim(-.13, len(order) - .8)
        ax.set_xticks(ticks)
        ax.set_xticklabels(['G' if k == 'terminal_greedy' else k for k in order])
        ax.set_ylabel('Elapsed time (s)', labelpad=3)
        ax.set_ylim(bottom=0)
        ax.yaxis.set_major_locator(MaxNLocator(5, steps=[1, 1.5, 2, 2.5, 3, 4, 5, 10]))
        ax.tick_params(length=0, pad=3, labelsize=7.5)
        for side in ('top', 'right', 'left'):
            ax.spines[side].set_visible(False)
        ax.spines['bottom'].set_color(rule)
        ax.spines['bottom'].set_linewidth(.7)
        ax.set_axisbelow(True)
        ax.grid(axis='y', color='#DDE6EB', lw=.5)
    top = 28 + 148 * rows
    key = 'Numbers indicate stage ends.   '
    if any(s['milestone'] == 'terminal_greedy' for s in stages):
        key += 'G = final greedy pass (CPU).   '
    label(8, top - 5, key + 'End = program exit.', 7.5, muted, ha='left')

    def table():
        line(8, 502, top + 6, ink, .85)
        xs = [11, 96, 126, 165, 222, 303, 370, 427, 481]
        label(264, top + 15, 'Wall time (s)', bold=True)
        label(454, top + 15, 'Class resolution (Å)', bold=True)
        line(187, 339, top + 22)
        line(405, 502, top + 22)
        headers = ['Dataset', 'Particles', 'Box', 'Classes', 'CPU', 'GPU', 'Speedup', 'CPU', 'GPU']
        for j, text in enumerate(headers):
            label(xs[j], top + 30, text, 7.8, {'CPU': cpu, 'GPU': gpu}.get(text, ink), True,
                  'left' if j == 0 else 'right' if j == 1 else 'center')
        line(8, 502, top + 38, muted)
        for i, r in enumerate(summary):
            vals = [r['dataset'], f"{r['particles']:,}", r['box_px'], r['classes']]
            vals.extend(f"{r[a + '_mean_s']:,.1f} ± {r[a + '_sd_s']:.1f}" for a in ('CPU', 'GPU'))
            vals.extend([f"{r['speedup']:.2f}×", f"{r['CPU_median_A']:.2f}", f"{r['GPU_median_A']:.2f}"])
            for j, text in enumerate(vals):
                label(xs[j], top + 48 + 17 * i, str(text), 8, ink, j in (0, 6),
                      'left' if j == 0 else 'right' if j == 1 else 'center')
        line(8, 502, h - 20, ink, .85)
        n = summary[0]['seeds_per_route']
        label(8, h - 10, f'Box width in pixels. Times are means ± SD over {n} seeds. '
              'Resolution is the median across seeds of particle-weighted class medians.', 7.3, muted, ha='left')

    table()
    stem = 'solve2D_' + ('M5' if device == 'm5' else 'Blackwell')
    for ext in ('pdf', 'svg', 'png'):
        fig.savefig(out / (stem + '.' + ext), dpi=450)
    plt.close(fig)
    h -= top
    top = 0
    fig = plt.figure(figsize=(w / 72, h / 72))
    table()
    fig.savefig(out / 'table.svg')
    plt.close(fig)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('--root', type=Path, help='archive folder, defaults to manifest folder')
    parser.add_argument('--device', choices=DEVICES, required=True)
    parser.add_argument('--seeds', nargs='+', type=int, default=[1, 2, 3])
    parser.add_argument('-o', '--out', type=Path, required=True)
    parser.add_argument('--tables-only', action='store_true')
    args = parser.parse_args()
    if len(args.seeds) < 2 or len(set(args.seeds)) != len(args.seeds):
        parser.error('provide at least two distinct seeds, without repeats')
    try:
        tables = collect(args.manifest, args.root or args.manifest.parent, args.device, args.seeds)
        args.out.mkdir(parents=True, exist_ok=True)
        write_tables(args.out, tables)
        if not args.tables_only:
            figure(args.out, tables[0], tables[2], args.device)
    except (OSError, ValueError, KeyError, tarfile.TarError) as e:
        parser.error(str(e))
    for row in tables[0]:
        print("{dataset}: CPU {CPU_mean_s:.1f} s, GPU {GPU_mean_s:.1f} s, {speedup:.2f}x".format(**row))


if __name__ == '__main__':
    main()
