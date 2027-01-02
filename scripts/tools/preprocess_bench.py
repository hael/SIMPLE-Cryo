#!/usr/bin/env python3
"""Summarize saved standalone SIMPLE BENCH directories. No SIMPLE installation needed.

As "preprocess_bench.py quiet [--wait S] [--report FILE] -- command ..." it runs a command that is being timed
and says whether the machine was quiet before and during it.
"""
import argparse
import csv
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time


COUNTERS = ('grid scores', 'continuous evaluations')
# What the fit counts since its continuous fits run in lockstep: their rounds and the fits that ended on the bound
# of rounds. Records written before leave these cells blank.
LOCKSTEP = ('continuous rounds', 'continuous fits on the bound')
# the starts scored around the best grid point of every defocus bin; blank in a record of a fit that searched otherwise
STARTS = ('lattice scores',)
# What the aligner counts for the whole frames ('global') and for the patches of a movie: of each stage the
# patches' iterations, the rounds its batches ran, the rows a round scored and what ended on a bound. Records
# written before the aligner counted them leave these cells blank.
SEARCHES = ('global', 'patch')
# The full-frame transforms a movie took at each of its sizes: at the padded size, where the native frames are
# reduced, at the work size and at the output size. Records written while a movie was worked on, summed and
# delivered on one scaled grid count the native and the scaled size instead.
TRANSFORMS = (('padded_transforms', 'transforms, padded size'), ('work_transforms', 'transforms, work size'),
              ('output_transforms', 'transforms, output size'))
SCALED_TRANSFORMS = (('native_transforms', 'transforms, native size'), ('scaled_transforms', 'transforms, scaled size'))
# a movie's sizes in such a record, as columns
SIZES = (('padded', 'padded size'), ('work', 'work size'), ('output', 'output size'), ('micrograph', 'micrograph size'))
SEARCH_COUNTS = ('discrete iterations', 'discrete rounds', 'discrete trials', 'discrete rows on the bound',
                 'continuous iterations', 'continuous rounds', 'continuous trials',
                 'continuous solves on the bound', 'continuous rows on the bound')
QUIET_CORES = 1.5   # CPU cores that processes outside the timed command may use, before it and on average during it
QUIET_BEFORE = 60.  # seconds measured before the command starts
QUIET_STEP = 5.     # seconds between samples: what a process uses after its last sample is not counted
NOT_QUIET = 75      # exit status of a run that was not quiet


def fields(body, family):
    result = {}
    for line in body.splitlines():
        if line.startswith(family.lower() + ' '):
            key, sep, value = line[len(family):].partition(':')
            if not sep or key.strip() in result:
                raise ValueError('missing separator or duplicate field in ' + line)
            result[key.strip()] = value.strip()
    return result


def records(folder):
    for family in ('PREPROCESS', 'MOTION_CORRECT', 'CTF_ESTIMATE'):
        paths = list(folder.glob(family + '_BENCH_PART*.txt'))
        if len(paths) != 1 or paths[0].name != family + '_BENCH_PART1.txt':
            raise ValueError('expected one PART1 file for ' + family)
        for raw in paths[0].read_text().split('*** BENCHMARK RECORD ***')[1:]:
            header, elapsed = raw.split('*** TIMINGS (s) ***')
            if not re.search(r'^record family\s+: ' + family + r'\s*$', header, re.M):
                raise ValueError('wrong record family in ' + str(paths[0]))
            if not re.search(r'^record partition\s+: 1\s*$', header, re.M):
                raise ValueError('expected partition 1')
            # What follows the timings repeats their labels: the patch search's steps, thread-seconds in older records.
            times = fields(re.split(r'\*\*\* (?:PATCH SEARCH STEPS|THREAD-SECONDS)', elapsed)[0], family)
            yield family, fields(header, family), {k: float(v) for k, v in times.items()}


def read_list(folder):
    data = list(records(folder))

    def group(name):
        return [(c, t) for f, c, t in data if f == name]

    (context, totals), = group('PREPROCESS')
    motion, ctf = group('MOTION_CORRECT'), group('CTF_ESTIMATE')
    n = len(motion)
    if not n or n != len(ctf) or context['stream'] != 'F':
        raise ValueError('expected complete standalone motion and CTF lists')
    for field in ('movies motion corrected', 'micrographs CTF estimated', 'exposures given'):
        if int(context[field]) != n:
            raise ValueError('incomplete list at ' + field)
    if min(int(context[k]) for k in ('process pid', 'threads')) < 1:
        raise ValueError('invalid worker PID or thread count')
    for family, meta, times in data:
        if any(meta[k] != context[k] for k in ('threads', 'process pid')):
            raise ValueError('inconsistent worker PID or thread count')
        if any(not math.isfinite(x) or x < 0 for x in times.values()):
            raise ValueError('invalid times in ' + family)
        if times['total time'] <= 0:
            raise ValueError('missing duration in ' + family)
        if times['% accounted for'] < 95:
            raise ValueError('under 95% accounted for in ' + family)
    for (m, _), (c, _) in zip(motion, ctf):
        if int(m['frames']) < 1:
            raise ValueError('invalid frame count')
        # the CTF is fitted on the micrograph that was delivered: the scaled grid of an older record
        if m['micrograph size' if 'micrograph size' in m else 'scaled size'] != c['size']:
            raise ValueError('motion and CTF grid mismatch')
        if Path(m['movie']).stem + '_forctf.mrc' != Path(c['micrograph']).name:
            raise ValueError('motion and CTF input order mismatch')
    keys = [key in c for c, _ in ctf for key in COUNTERS]
    if any(keys) and not all(keys):
        raise ValueError('incomplete CTF counters')
    keys = [key in c for c, _ in ctf for key in LOCKSTEP]
    if any(keys) and not all(keys):
        raise ValueError('incomplete counts of the CTF fit in lockstep')
    if any(int(c[key]) < 0 for c, _ in ctf for key in COUNTERS + STARTS + LOCKSTEP if key in c):
        raise ValueError('negative CTF work count')
    # older records hold the iterations alone
    names = [search + ' ' + key for search in SEARCHES for key in SEARCH_COUNTS]
    keys = [name in m for m, _ in motion for name in names if not name.endswith('iterations')]
    if any(keys) and not all(keys):
        raise ValueError('incomplete alignment counters')
    if any(int(m[name]) < 0 for m, _ in motion for name in names if name in m):
        raise ValueError('negative alignment count')
    # records written since a movie is a stack count its transforms: one a native frame, and at least the sums'
    keys = [name in m for m, _ in motion for _, name in SCALED_TRANSFORMS]
    if any(keys) and not all(keys):
        raise ValueError('incomplete transform counts')
    if any(int(m['transforms, native size']) != int(m['frames']) or int(m['transforms, scaled size']) < 2
           for m, _ in motion if 'transforms, native size' in m):
        raise ValueError('a native frame is transformed once, and the sums take two transforms at least')
    # records with the sizes of the correction: all of them, in their order, and the transforms at each
    keys = [name in m for m, _ in motion for _, name in SIZES + TRANSFORMS]
    if any(keys) and not all(keys):
        raise ValueError('incomplete sizes or transform counts')
    for m, _ in motion:
        if 'work size' not in m:
            continue
        native, padded, work, output, micrograph = (tuple(int(n) for n in m[name].split(' x ')) for name in
                                                    ('native size',) + tuple(name for _, name in SIZES))
        if not all(n <= p and o <= w <= p and g <= o for n, p, w, o, g in zip(native, padded, work, output, micrograph)):
            raise ValueError('the work size lies from the output size to the padded size, the micrograph within the output')
        # the sum for display takes an inverse at the output size, and so does every later sum but a warped one
        # of a movie whose work size is its output size, which is delivered as it was warped
        if int(m['transforms, padded size']) != int(m['frames']) or int(m['transforms, output size']) < (1 if work == output else 2):
            raise ValueError('a native frame is transformed once, and the sums take their inverses at the output size')
    return context, totals, motion, ctf, min(t['% accounted for'] for _, _, t in data)


def summarize(folder, per_movie=False):
    context, totals, motion, ctf, coverage = read_list(folder)
    if per_movie:
        for (m, times), (c, fit) in zip(motion, ctf):
            yield movie_fields(folder, [(m, times)], [(c, fit)], context, coverage,
                               movie=m['movie'], native=m['native size'], grid=c['size'],
                               patches=m['patches'], accepted=m['patch model accepted'])
        return
    row = movie_fields(folder, motion, ctf, context, coverage, worker_s=totals['total time'],
                       worker_peak_rss_bytes=int(context['peak RSS (bytes)']))
    for field, name in TRAFFIC:
        row[field] = context.get('GPU ' + name, '')
    yield row


def movie_fields(folder, motion, ctf, context, coverage, **extra):
    def elapsed(*keys):
        return round(sum(t[k] for _, t in motion for k in keys), 6)

    row = dict(bench=str(folder), route=context.get('compute route', 'unrecorded'),
               pid=context['process pid'], threads=context['threads'], movies=len(motion),
               frames=sum(int(m['frames']) for m, _ in motion),
               min_accounted_pct=coverage,
               input_s=elapsed('setup', 'header and dimensions', 'frame allocation',
                               'frame reading', 'EER decoding', 'gain correction', 'outlier curation'),
               read_s=elapsed('frame reading'), decode_s=elapsed('EER decoding'),
               crop_s=elapsed('transform and crop'),
               shift_s=elapsed('frame shift'), inverse_s=elapsed('frames to real space'),
               shift_and_real_s=elapsed('frame shift', 'frames to real space'),
               patch_search_s=elapsed('patch search'),
               patches_searched=sum(int(m['patches searched']) for m, _ in motion),
               patch_cont_iterations=sum(int(m['patch continuous iterations']) for m, _ in motion),
               plain_s=elapsed('sum for the CTF'), dose_s=elapsed('dose weighting'),
               weighted_s=elapsed('weighted sum'),
               combined_sums_s=elapsed('sum for the CTF', 'dose weighting', 'weighted sum'),
               motion_s=elapsed('total time'),
               ctf_s=round(sum(t['total time'] for _, t in ctf), 6))
    row.update(extra)
    for name in COUNTERS + STARTS + LOCKSTEP:
        counts = [int(c[name]) for c, _ in ctf if name in c]
        row['ctf_' + name.lower().replace(' ', '_')] = sum(counts) if counts else ''
    for search in SEARCHES:
        for name in SEARCH_COUNTS:
            if (search, name) == ('patch', 'continuous iterations'):
                continue  # patch_cont_iterations, which older records have too
            counts = [int(m[search + ' ' + name]) for m, _ in motion if search + ' ' + name in m]
            row[search + '_' + name.replace(' ', '_')] = sum(counts) if counts else ''
    for field, name in SCALED_TRANSFORMS + TRANSFORMS:
        counts = [int(m[name]) for m, _ in motion if name in m]
        row[field] = sum(counts) if counts else ''
    for field, name in SIZES:
        found = sorted({m[name] for m, _ in motion if name in m})
        row[field] = found[0] if len(found) == 1 else ('mixed' if found else '')
    batches = [int(m['native frames a batch']) for m, _ in motion if 'native frames a batch' in m]
    row['frames_a_batch'] = min(batches) if batches else ''
    return row


# Optional counters in saved device runs. CPU records leave these cells blank.
TRAFFIC = (
    ('gpu_calls', 'library calls (pass)'), ('gpu_wait_s', 'device wait (s)'),
    ('gpu_peak_bytes', 'peak memory (bytes)'), ('frames_in_bytes', 'bytes sent, movie frames'),
    ('frames_out_bytes', 'bytes fetched, movie frames'), ('plain_in_bytes', 'bytes sent, plain sum'),
    ('plain_out_bytes', 'bytes fetched, plain sum'))

# The records of picking and extraction, one a micrograph: segmentation, reference picking and extraction
PICK_FAMILIES = ('SEGPICK', 'PICK', 'EXTRACT')
# What a picker's record says of its state's lifetimes: the builds of the state of a micrograph's geometry against
# the micrographs picked, and the bytes held by what lasts the process, a geometry and a micrograph. The cells are
# blank for extraction and for records written before these lines.
LIFETIMES = ('process', 'geometry', 'micrograph')


def pick_records(folder):
    """Every record of picking and extraction in a BENCH folder, by family, partition file and order: the family,
    the partition, the context and the wall seconds of the timings, without the sections that follow them. A file
    holds at least one record, and each record names its micrograph and the partition of its file."""
    found = False
    for family in PICK_FAMILIES:
        for path in sorted(folder.glob(family + '_BENCH_PART*.txt')):
            found = True
            records = path.read_text().split('*** BENCHMARK RECORD ***')[1:]
            if not records:
                raise ValueError('no record in ' + str(path))
            for raw in records:
                header, sep, elapsed = raw.partition('*** TIMINGS (s) ***')
                part = re.search(r'^record partition\s+: (\d+)\s*$', header, re.M)
                if not sep or not part or not re.search(r'^record family\s+: ' + family + r'\s*$', header, re.M):
                    raise ValueError('expected the family, the partition and the timings in ' + str(path))
                named = re.fullmatch(family + r'_BENCH_PART(\d+)\.txt', path.name)
                if not named or int(named.group(1)) != int(part.group(1)):
                    raise ValueError('a record of partition {} in {}'.format(part.group(1), path))
                context = fields(header, family)
                if not context.get('micrograph'):
                    raise ValueError('a record without its micrograph in ' + str(path))
                times = {k: float(v) for k, v in fields(elapsed.split('***')[0], family).items()}
                if 'total time' not in times or any(not math.isfinite(x) or x < 0 for x in times.values()):
                    raise ValueError('missing or invalid times in ' + str(path))
                yield family, int(part.group(1)), context, times
    if not found:
        raise ValueError('no record of picking or extraction')


def lifetime_cells(context):
    """A picker's lines of its state's lifetimes as cells: 'geometry builds : B of M' and
    'bytes held : process P geometry G micrograph N', all integers; blank where the record has no such line."""
    cells = dict(geometry_builds='', micrographs_picked='', **{'bytes_' + name: '' for name in LIFETIMES})
    if 'geometry builds' in context:
        builds = re.fullmatch(r'(\d+) of (\d+)', context['geometry builds'])
        if not builds:
            raise ValueError('malformed geometry builds: ' + context['geometry builds'])
        cells.update(geometry_builds=int(builds.group(1)), micrographs_picked=int(builds.group(2)))
    if 'bytes held' in context:
        held = re.fullmatch(' '.join(name + r' (\d+)' for name in LIFETIMES), context['bytes held'])
        if not held:
            raise ValueError('malformed bytes held: ' + context['bytes held'])
        cells.update({'bytes_' + name: int(n) for name, n in zip(LIFETIMES, held.groups())})
    return cells


def pick_rows(folder):
    """The records in long form: a row for each step of a record and one for its total, with the share of the
    total that the steps account for, and the record's lines of its state's lifetimes."""
    count = {}
    for family, part, context, times in pick_records(folder):
        count[family] = count.get(family, 0) + 1
        accounted = times.pop('% accounted for', '')
        cells = lifetime_cells(context)
        for step, seconds in times.items():
            yield dict(bench=str(folder), family=family, part=part, record=count[family],
                       micrograph=context['micrograph'], threads=context['threads'], step=step,
                       seconds=seconds, accounted_pct=accounted, **cells)


def cpu_seconds(text):
    """A ps time: [days-][hours:]minutes:seconds."""
    days, _, clock = text.rpartition('-')
    seconds = 0.
    for part in clock.split(':'):
        seconds = 60*seconds + float(part)
    return 86400*int(days or 0) + seconds


def sample():
    """The clock, every process's parent and CPU seconds, the swap-outs, the memory pressure and the load."""
    processes = {}
    for line in subprocess.check_output(['ps', '-Ao', 'pid=,ppid=,time=']).decode().splitlines():
        pid, parent, used = line.split()
        processes[int(pid)] = (int(parent), cpu_seconds(used))
    if sys.platform == 'darwin':
        swapouts = int(re.search(r'Swapouts:\s+(\d+)', subprocess.check_output(['vm_stat']).decode()).group(1))
        pressure = subprocess.check_output(['sysctl', '-n', 'kern.memorystatus_vm_pressure_level']).decode().strip()
    else:
        swapouts = int(re.search(r'^pswpout (\d+)', Path('/proc/vmstat').read_text(), re.M).group(1))
        stalls = Path('/proc/pressure/memory')
        pressure = stalls.read_text().split()[1] if stalls.exists() else ''
    return dict(clock=time.time(), processes=processes, swapouts=swapouts, pressure=pressure,
                load=os.getloadavg()[0])


def grow(own, processes):
    """Add the descendants of a set of processes to it. A member stays one when its parent has gone; a process
    that left its parent before a sample saw it there counts as outside."""
    found = True
    while found:
        found = {pid for pid, (parent, _) in processes.items() if parent in own and pid not in own}
        own |= found


def cores(samples, own):
    """The mean number of cores that the processes outside a set used over consecutive samples. A process that
    started between two samples counts with all its time."""
    used = math.fsum(max(seconds - a['processes'].get(pid, (0, 0.))[1], 0.)
                     for a, b in zip(samples, samples[1:])
                     for pid, (_, seconds) in b['processes'].items() if pid not in own)
    return used / (samples[-1]['clock'] - samples[0]['clock'])


def verdict(before, during, own):
    """The cores used outside before and during a run, the growth of the swap-outs during it, and whether that
    was quiet."""
    early, late = cores(before, own), cores(during, own)
    swapped = during[-1]['swapouts'] - during[0]['swapouts']
    return early, late, swapped, early <= QUIET_CORES and late <= QUIET_CORES and swapped <= 0


def quiet(argv):
    parser = argparse.ArgumentParser(prog='preprocess_bench.py quiet', description='Run a command that is being '
                                     'timed; exit with status {} if the machine was not quiet.'.format(NOT_QUIET))
    parser.add_argument('--wait', type=float, default=0., help='seconds to wait for a quiet start')
    parser.add_argument('--report', type=Path, help='file for the verdict and the samples (default: stderr)')
    parser.add_argument('command', nargs='+', help='the command, after --')
    args = parser.parse_args(argv)
    if not shutil.which(args.command[0]):
        parser.error('no such command: ' + args.command[0])
    if args.report:
        args.report.write_text('')
    own = {os.getpid()}
    before = [sample()]
    began = before[0]['clock']
    while True:
        time.sleep(QUIET_STEP)
        before.append(sample())
        if before[-1]['clock'] - before[0]['clock'] < QUIET_BEFORE:
            continue
        while before[-1]['clock'] - before[1]['clock'] >= QUIET_BEFORE:
            del before[0]
        if cores(before, own) <= QUIET_CORES or before[-1]['clock'] - began >= QUIET_BEFORE + args.wait:
            break
    child = subprocess.Popen(args.command)
    during = [sample()]
    while child.returncode is None:
        try:
            child.wait(QUIET_STEP)
        except subprocess.TimeoutExpired:
            pass
        during.append(sample())
        grow(own, during[-1]['processes'])
    status = child.returncode if child.returncode >= 0 else 128 - child.returncode  # a signal, as a shell says it
    early, late, swapped, ok = verdict(before, during, own)
    lines = ['quiet: {}'.format('yes' if ok else 'no'),
             'cores used outside in the {:.0f} s before: {:.2f}'.format(before[-1]['clock'] - before[0]['clock'], early),
             'cores used outside during the run, mean: {:.2f}'.format(late),
             'swap-outs during the run: {}'.format(swapped),
             'limit (cores): {}'.format(QUIET_CORES),
             'seconds sampled before the start: {:.1f}'.format(before[-1]['clock'] - began),
             'command status: {}'.format(status),
             'seconds,part,cores_outside,swapouts,pressure,load']
    for part, samples in (('before', before), ('during', during)):
        for a, b in zip(samples, samples[1:]):
            lines.append('{:.1f},{},{:.2f},{},{},{:.2f}'.format(
                b['clock'] - during[0]['clock'], part, cores([a, b], own), b['swapouts'], b['pressure'], b['load']))
    text = '\n'.join(lines) + '\n'
    if args.report:
        args.report.write_text(text)
    else:
        sys.stderr.write(text)
    return status or (0 if ok else NOT_QUIET)


def main():
    if sys.argv[1:2] == ['quiet']:
        return quiet(sys.argv[2:])
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--movies', action='store_true', help='one row per movie in input order')
    parser.add_argument('--picks', action='store_true', help='one row per step of every record of picking and '
                        'extraction (SEGPICK, PICK, EXTRACT), in long form')
    parser.add_argument('bench', nargs='+', type=Path, help='standalone single-worker BENCH directory')
    args = parser.parse_args()
    rows = []
    for folder in args.bench:
        try:
            rows.extend(pick_rows(folder) if args.picks else summarize(folder, args.movies))
        except (KeyError, ValueError, OSError) as exc:
            parser.error('{}: {}'.format(folder, exc))
    writer = csv.DictWriter(sys.stdout, fieldnames=list(rows[0]), lineterminator='\n')
    writer.writeheader()
    writer.writerows(rows)


if __name__ == '__main__':
    sys.exit(main())
