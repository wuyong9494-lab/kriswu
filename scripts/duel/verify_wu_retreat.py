"""Test the rendered odachi and gloves against both thighs, before GPU displacement.

From the repository root:
blender -b --factory-startup --python-exit-code 1 -P scripts/duel/verify_wu_retreat.py -- CAPTURE WU_GLB OUTPUT_CSV
Use the same private asset as the two-controller Unity run. Control runs may
overlap. A missing sample, untested branch or overlap in guided runs fails.
"""
import csv
import itertools
from pathlib import Path
import sys

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from verify_wu_sleeve import BVHTree, intersect, key, load, rotation, skin
from verify_wu_heavy_rates import check_retreat


def pose(rows):
    result = {}
    for r in rows:
        n = r['bone']
        if n in result:
            raise ValueError('Duplicate joint ' + n)
        rot = rotation(*(float(r['q'+a]) for a in 'xyzw'))
        result[n] = (rot * [float(r['s'+a]) for a in 'xyz'], np.array([float(r[a]) for a in 'xyz']))
    return result


def gap(a, b):
    # Symmetric vertex/surface sample, clipped at 80 mm. This is diagnostic
    # only. An edge can get closer. The gate uses triangle intersections.
    points, _ = a
    vertices, tree = b
    ids = np.where(np.all((points > vertices.min(0)-.08) & (points < vertices.max(0)+.08), axis=1))[0]
    nearest = (tree.find_nearest(points[i], .08) for i in ids)
    return min((p[3] for p in nearest if p[0] is not None), default=.08)


def main(root, model, output):
    check_retreat(root)
    doc, array = load(model)
    names = ['Flame_Legs', 'mesh_wpn_Shogun_base_r', 'Reed_Glove_L', 'Reed_Glove_R']
    names += ['Flame_Top', 'Flame_Armor', 'Flame_Body', 'Flame_Details', 'WuYong_HighResHead', 'Flame_Gorget']
    extra = [(1, n) for n in (2, 4, 5, 6, 7, 8, 9)] + [(2, 5), (2, 7), (3, 4)]
    surfaces = [skin(doc, array, n) for n in names]
    faces = [s[1].tolist() for s in surfaces]
    with (root / 'retreat.csv').open() as inp:
        clock = {key(r): int(r['sim']) for r in csv.DictReader(inp)}
    failures = []
    report = []
    n = 0
    with output.open('w') as out, (root / 'retreat_rig.csv').open() as stream:
        writer = csv.writer(out)
        writer.writerow(['test', 'side', 't', 'sim', 'mesh', 'pairs', 'sampleMmMax80'])
        for track, items in itertools.groupby(csv.DictReader(stream), key):
            sim = clock.pop(track)
            joints = pose(items)
            vertices = [surface[2](joints) for surface in surfaces]
            bounds = [(v.min(0), v.max(0)) for v in vertices]

            def part(i):
                v = vertices[i]
                return v, BVHTree.FromPolygons(v.tolist(), faces[i], all_triangles=True)
            legs = part(0)
            for i in range(1, 4):
                other = part(i)
                contacts = len(legs[1].overlap(other[1]))
                distance = 0. if contacts else min(gap(legs, other), gap(other, legs))
                writer.writerow([*track, sim, names[i], contacts, round(1000*distance, 4)])
                n += 1
                if contacts and track[0].startswith('new_'):
                    failures.append((track, sim, names[i], contacts))
            hits = []
            for i, j in extra:
                lo, hi = bounds[i]
                a, b = bounds[j]
                contacts = 0
                if not ((lo > b) | (hi < a)).any():
                    left = intersect(surfaces[i][1], vertices[i], a, b)
                    right = intersect(surfaces[j][1], vertices[j], lo, hi)
                    if left is not None and right is not None:
                        contacts = len(left.overlap(right))
                hits.append(contacts)
                n += 1
                if contacts and track[0].startswith('new_'):
                    failures.append((track, sim, names[i], names[j], contacts))
            report.append([*track, sim, *hits])
    with output.with_name(output.stem + '_body.csv').open('w') as out:
        writer = csv.writer(out)
        writer.writerow(['test', 'side', 't', 'sim'] + [names[i] + ' / ' + names[j] for i, j in extra])
        writer.writerows(report)
    if clock or failures:
        raise RuntimeError((len(clock), 'missing poses', len(failures), 'intersections', failures[:8]))
    print('PASS', n, 'mesh pairs, no guided intersections')


if __name__ == '__main__':
    main(*map(Path, sys.argv[sys.argv.index('--')+1:]))
