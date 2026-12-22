#!/usr/bin/env python3
"""Compare the dark outer edge of the blade on fixed game-camera draws at 720p."""
import argparse
import csv
import math
from pathlib import Path
from statistics import mean, median
from PIL import Image
from verify_parry_glint import verify, require


def crossings(section, side):
    """Estimate the back edge from the socket, independently of brightness."""
    for j in range(1, 5):
        a, b = section[j], section[j+1]
        require(b[1] < a[1]-1, "Non-upright profile")
        dx = (a[0]-b[0])/(a[1]-b[1])
        for y in range(math.ceil(b[1]-.5), math.ceil(a[1]-.5)):
            t = (y+.5-b[1])/(a[1]-b[1])
            center = b[0]+(y+.5-b[1])*dx
            width = abs(t*(a[2]-dx*a[3])+(1-t)*(b[2]-dx*b[3]))
            if width >= 3:
                yield y, round(center-side*width-.5)


def samples(pixels, x, y, side):
    result = {}
    for i in range(-6, 7):
        r,g,b = pixels[x+side*i, y][:3]
        result[i] = .2126*r+.7152*g+.0722*b
    return result


def locate(row, threshold):
    positions = [i+(row[i]-threshold)/(row[i]-row[i+1]) for i in range(-4,4)
                 if row[i] >= threshold > row[i+1]]
    if len(positions) == 1:
        return positions[0]


def evaluate(before, after, section, side):
    positions = {}
    contrasts, shifts = [], []
    candidates = 0
    for y, x in crossings(section, side):
        require(6 <= x < 1274 and 0 <= y < 720, "Off-camera profile")
        candidates += 1
        rows = [samples(pixels, x, y, side) for pixels in (before, after)]
        bands = [([r[i] for i in (-6,-5,-4)], [r[i] for i in (3,4,5)]) for r in rows]
        outer,inner = bands[0]
        # Reject crossing weapons, fingers, sparks and non-sky rows using
        # only the original image. The threshold stays fixed for both draws.
        if median(outer)-median(inner) < 35 or any(max(a)-min(a)>25 for a in (outer,inner)):
            continue
        threshold = .5*(median(outer)+median(inner))
        coords = [locate(r, threshold) for r in rows]
        if None in coords:
            continue
        positions[y] = [x+side*c for c in coords]
        shifts.append(abs(coords[1]-coords[0]))
        contrasts.append([median(bg)-median(fg) for bg,fg in bands])
    # Row-to-row change of slope rejects constant tilt. Do not connect gaps.
    steps = [[abs(positions[y-1][k]-2*p[k]+positions[y+1][k]) for k in (0,1)]
             for y,p in positions.items() if y-1 in positions and y+1 in positions]
    require(len(steps)>=24, f"Not enough contiguous rows ({len(steps)})")
    return [candidates,len(positions),len(steps),
            *(round(mean(v),4) for v in zip(*steps)),
            *(round(median(v),2) for v in zip(*contrasts)), round(median(shifts),4)]


def measure(base):
    for name, section in sorted(verify(base, edge=True).items()):
        control = base/('aa_off_'+name)
        if not control.is_file():
            continue
        side = int(name.split('_')[2])
        with Image.open(control) as a, Image.open(base/name) as b:
            require(a.size == b.size == (1280,720), 'Wrong size')
            yield [name,*evaluate(a.load(), b.load(), section, side)]


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder',type=Path)
    parser.add_argument('--csv',type=Path)
    parser.add_argument('--strict',action='store_true',help='Check stair steps, contrast and edge position')
    args = parser.parse_args()
    results = list(measure(args.folder))
    require(len(results) == 8, "Expected exactly eight paired draws")
    if args.csv:
        with args.csv.open('w',newline='',encoding='utf8') as dest:
            writer=csv.writer(dest)
            writer.writerow('frame,candidates,tracked,triples,offStep,onStep,offContrast,onContrast,shift'.split(','))
            writer.writerows(results)
    for row in results:
        print(*row)
    print('mean edge step',round(mean(r[4] for r in results),4),round(mean(r[5] for r in results),4))
    print('median contrast retained',round(median(r[7]/r[6] for r in results),4))

    if args.strict:
        require(mean(r[5] for r in results)<mean(r[4] for r in results), "Average contour is rougher")
        for name,_,tracked,_,before,after,off,on,shift in results:
            require(tracked>=60 and shift<.5, f"Poor contour tracking {name}")
            require(on>=off*.90, f"Contrast lost {name}")
            if name.endswith('_12.png'):
                require(after<=.85*before, f"Insufficient improvement in raised guard {name}")
