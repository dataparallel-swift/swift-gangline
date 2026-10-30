#!/usr/bin/env python3
"""Summarize isolated or full-program reduction JSONL without mixing audit timings."""

import argparse
import collections
import json
import statistics

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("paths", nargs="+")
args = parser.parse_args()
for path in args.paths:
    groups = collections.defaultdict(list)
    with open(path, encoding="utf-8") as records:
        for line in records:
            record = json.loads(line)
            n = record["elements"]
            if "stage" in record:
                calls = record["allocationCalls"]
                metric = "allocations" if calls else "microseconds"
                samples = calls or [ns / 1000 for ns in record["nanoseconds"]]
                groups[n, record["stage"], metric].extend(samples)
            else:
                for sample in record["samples"]:
                    for metric, value in sample.items():
                        if "Allocation" in metric or "allocation" in metric:
                            groups[n, record["implementation"], metric].append(value)
                        elif not record["instrumented"]:
                            label = metric.removesuffix("Nanoseconds") + "Microseconds"
                            groups[n, record["implementation"], label].append(value / 1000)
    print(path)
    for (n, stage, metric), samples in sorted(groups.items()):
        print(f"{n:7d} {stage:30s} {metric:34s} {statistics.median(samples):12.3f}")
