#!/usr/bin/env python3
"""Summarize saved standalone SIMPLE BENCH directories. No SIMPLE installation needed."""
import argparse
import csv
import math
from pathlib import Path
import re
import sys


COUNTERS = ('grid scores', 'DE scores', 'continuous evaluations')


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
            # Patch wall times and thread-seconds can have identical labels.
            times = fields(elapsed.partition('*** THREAD-SECONDS')[0], family)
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
        if m['scaled size'] != c['size']:
            raise ValueError('motion and CTF grid mismatch')
        if Path(m['movie']).stem + '_forctf.mrc' != Path(c['micrograph']).name:
            raise ValueError('motion and CTF input order mismatch')
    keys = [key in c for c, _ in ctf for key in COUNTERS]
    if any(keys) and not all(keys):
        raise ValueError('incomplete CTF counters')
    if any(int(c[key]) < 0 for c, _ in ctf for key in COUNTERS if key in c):
        raise ValueError('negative CTF work count')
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
    for name in COUNTERS:
        counts = [int(c[name]) for c, _ in ctf if name in c]
        row['ctf_' + name.lower().replace(' ', '_')] = sum(counts) if counts else ''
    return row


# Optional counters in saved device runs. CPU records leave these cells blank.
TRAFFIC = (
    ('gpu_calls', 'library calls (pass)'), ('gpu_wait_s', 'device wait (s)'),
    ('gpu_peak_bytes', 'peak memory (bytes)'), ('frames_in_bytes', 'bytes sent, movie frames'),
    ('frames_out_bytes', 'bytes fetched, movie frames'), ('plain_in_bytes', 'bytes sent, plain sum'),
    ('plain_out_bytes', 'bytes fetched, plain sum'))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--movies', action='store_true', help='one row per movie in input order')
    parser.add_argument('bench', nargs='+', type=Path, help='standalone single-worker BENCH directory')
    args = parser.parse_args()
    rows = []
    for folder in args.bench:
        try:
            rows.extend(summarize(folder, args.movies))
        except (KeyError, ValueError, OSError) as exc:
            parser.error('{}: {}'.format(folder, exc))
    writer = csv.DictWriter(sys.stdout, fieldnames=list(rows[0]), lineterminator='\n')
    writer.writeheader()
    writer.writerows(rows)


if __name__ == '__main__':
    main()
