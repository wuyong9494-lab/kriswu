#!/usr/bin/env python3
"""Check both directions and measure Wu's live parry cue on projected blade sections."""
import argparse
import csv
import math
import struct
from collections import defaultdict
from pathlib import Path
from statistics import median


def require(ok, message):
    if not ok:
        raise ValueError(message)


def read(path):
    with path.open(encoding='utf-8-sig', newline='') as stream:
        yield from csv.DictReader(stream)


def verify(base, edge=False):
    views = defaultdict(dict)
    for r in read(base/'blade_view.csv'):
        name, index = r['shot'], int(r['section'])
        require(index in range(6) and index not in views[name], 'Duplicate/invalid section')
        x, y, dx, dy = [float(r[k]) for k in ('x', 'y', 'offsetX', 'offsetY')]
        require(0 < x < 1 and 0 < y < 1 and 0 < math.hypot(dx, dy) < .1, f'Projection {name}')
        views[name][index] = x*1280, (1-y)*720, dx*1280, -dy*720
    titles = set()
    health = set()
    for r in read(base/'glint.csv'):
        side, tick = int(r['side']), int(r['t'])
        name = f'look_Sanctuary_{side}_glint_{tick:02}.png'
        require(r['shot'] == name and name not in titles, f'Unexpected frame {name}')
        titles.add(name)
        live = 11 <= tick < 14
        require(int(r['pressed']) == int(tick == 11), f'Input {name}')
        require(int(r['glint']) == int(live) and (int(r['window']) > 0) == live, f'Glint {name}')
        require(int(r['deflects']) == int(tick >= 14), f'Deflection {name}')
        require(not live or int(r['guarding']) == 1, f'No guard {name}')
        require(len(views[name]) == 6, f'Missing sections {name}')
        health.add(int(r['hp']))
        prefixes = ['']
        if edge and 11 <= tick <= 14:
            prefixes.append('aa_off_')
        elif live:
            prefixes.append('old_')
        for prefix in prefixes:
            with (base/(prefix+name)).open('rb') as frame:
                header = frame.read(24)
                require(header[:8] == b'\x89PNG\r\n\x1a\n' and
                        struct.unpack('>II',header[16:24]) == (1280,720), f'PNG {prefix}{name}')
                frame.seek(-12, 2)
                require(frame.read(8) == b'\0\0\0\0IEND', f'Truncated {prefix}{name}')
    expected = {f'look_Sanctuary_{side}_glint_{i:02}.png' for side in (1,-1) for i in range(10,17)}
    require(set(views) == titles == expected, 'Incomplete timelines')
    require(len(health) == 1 and min(health) > 0, 'Unexpected damage')
    print('14 live frames,', 8 if edge else 6, 'paired redraws, one deflection at step 14 per side')
    return views


def sample(image, sections):
    # Estimate the visible blade width independently of pixel brightness.
    pixels = image.load()
    values = []
    used = 0
    for i in range(6):
        x,y,dx,dy = sections[i]
        a,b = sections[max(0,i-1)], sections[min(5,i+1)]
        length = math.dist(a[:2],b[:2])
        require(length > 1, 'Degenerate projection')
        u,v = (b[0]-a[0])/length, (b[1]-a[1])/length
        width = abs(u*dy-v*dx)
        if width < 2:
            continue
        used += 1
        d = math.ceil(width+4)
        for j in range(int(y)-d,int(y)+d+1):
            for k in range(int(x)-d,int(x)+d+1):
                h,w = k+.5-x,j+.5-y
                if abs(h*u+w*v) <= 3 and abs(w*u-h*v) <= .9*width:
                    require(0 <= k < image.width and 0 <= j < image.height, 'Sample off camera')
                    r,g,blue = pixels[k,j][:3]
                    values.append(.2126*r + .7152*g + .0722*blue)
    require(values, 'No visible section at least four pixels wide')
    values.sort()
    q = lambda frac: values[round((len(values)-1)*frac)]
    return used,len(values),round(median(values),2),round(q(.9)-q(.1),2),sum(y>=235 for y in values)


def measure(base, views, output, edge=False):
    control = 'aa_off_' if edge else 'old_'
    from PIL import Image
    with output.open('w', encoding='utf8', newline='') as stream:
        writer = csv.writer(stream)
        writer.writerow(('file','sections','samples','median','p90_p10','above235'))
        for name,sections in sorted(views.items()):
            if not (base/(control+name)).is_file():
                continue
            for prefix in (control, ''):
                with Image.open(base/(prefix+name)) as im:
                    row = sample(im, sections)
                writer.writerow((prefix+name, *row))
                print(prefix+name,*row)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory',type=Path)
    parser.add_argument('--csv',type=Path, help='Measure display RGB values with Pillow')
    parser.add_argument('--edge', action='store_true', help='Compare the same frame without the final colour AA pass')
    args = parser.parse_args()
    sections = verify(args.directory, args.edge)
    if args.csv:
        measure(args.directory, sections, args.csv, args.edge)
