#!/usr/bin/env python3
"""Score a two-source FLEX run against simulation labels in stack order."""

import argparse
from collections import Counter
import json
import math
from pathlib import Path
import sys

# The installed tools and resource_planner share a directory.
if Path(__file__).resolve().parent.name == "tools":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from resource_planner.workflows.solve2d import assignment_metrics


def score(labels, coordinates):
    """Match by particle index, counting unassigned rows only for coverage and sign."""
    truth = [int(word) for word in labels.read_text().split()]
    sources = sorted(set(truth))
    if len(sources) != 2:
        raise ValueError("expected exactly two source labels")
    seen = set()
    assigned, expected = [], []
    counts = {source: Counter() for source in sources}
    positive, negative = 0, 0
    with coordinates.open() as rows:
        header = next(rows, "").lstrip("#").split()
        particle, label, first = (header.index(key) for key in ("particle", "label", "z1"))
        for line, row in enumerate(rows, 2):
            if not row.strip() or row.lstrip().startswith("#"):
                continue
            fields = row.split()
            if len(fields) != len(header):
                raise ValueError("wrong column count at line {}".format(line))
            index = int(fields[particle])
            if index in seen or not 1 <= index <= len(truth):
                raise ValueError("duplicate or out-of-range particle {}".format(index))
            seen.add(index)
            state = int(fields[label])
            z = float(fields[first])
            if state < 0 or not math.isfinite(z):
                raise ValueError("invalid label or coordinate for particle {}".format(index))
            source = truth[index - 1]
            counts[source][state] += 1
            if state:
                assigned.append(state)
                expected.append(source)
            # Either sign convention is valid. A zero separates neither source.
            signed = z if source == sources[0] else -z
            positive += signed > 0
            negative += signed < 0
    if len(seen) != len(truth):
        raise ValueError("incomplete particle table")
    if len(assigned) < 2:
        raise ValueError("need at least two assigned particles for ARI")
    metrics = assignment_metrics(expected, assigned)
    return dict(particles=len(truth), assigned=len(assigned), coverage=len(assigned) / len(truth),
                ari=metrics["adjusted_rand_index"], separation=max(positive, negative) / len(truth),
                source_by_state=counts)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("labels", type=Path, help="simulation labels.txt")
    parser.add_argument("coordinates", type=Path, help="flex_pca_coordinates.txt")
    args = parser.parse_args()
    try:
        print(json.dumps(score(args.labels, args.coordinates), sort_keys=True, allow_nan=False))
    except (OSError, ValueError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
