#!/usr/bin/env python3
"""Compare two CaptureCourt runs. Render offline HTML with ImageMagick 7."""
import argparse
import base64
import csv
import json
import subprocess
from pathlib import Path

FIGHTERS = [
    ("WuYong", "吴庸", "断潮", "短斩命中即可提前转防，挥空时要等收招。"),
    ("XuXiao", "徐骁", "沉山", "重剑起手慢，弹开对手后要马上出手。"),
    ("SunDeng", "孙登", "回澜", "别贴到棍根。拉开一点，让棍梢打到对手。"),
    ("LiuQuanwei", "刘泉纬", "贴身", "近身才容易打中。命中后能夺回部分架势。"),
]
FIELDS = "side t gap a b hp otherhp posture otherposture blocks parries clashes catch legacy".split()


def read(folder, name, side):
    with (folder / f"spar_{name}.csv").open() as stream:
        return [r for r in csv.DictReader(stream) if int(r["side"]) == side]


def picture(path, width):
    # Keep the same centered camera crop for both runs and both headings.
    pixels = subprocess.check_output(["magick", str(path), "-crop", "410x274+115+54", "+repage",
                                      "-resize", f"{width}x", "-strip", "-quality", "56",
                                      "-define", "webp:method=6", "webp:-"])
    return "data:image/webp;base64," + base64.b64encode(pixels).decode("ascii")


def compare(before, after, key, hero, side, width):
    a, b = (read(root, key, side) for root in [before, after])
    if len(a) != len(b) or len(b) < 240:
        raise ValueError(f"{key} / {side} incomplete bout")
    for tick, (old, new) in enumerate(zip(a,b)):
        diff = [k for k in FIELDS if old[k] != new[k]]
        if diff or int(new["t"]) != tick:
            raise ValueError(f"{key} / {side} tick {tick} differs: {diff}")
    # Same first-contact predicate as SF4CourtCheck.
    row = next(r for r in b if any(int(r[k]) for k in ("blocks","parries","clashes"))
               or any(int(r[k]) < int(b[0][k]) for k in ("hp", "otherhp")))
    title = "面向右" if side == 1 else "面向左"
    figures = []
    for root, label in [(before,"调整前"),(after,"调整后")]:
        src = picture(root / f"spar_{key}_{side}.jpg",width)
        figures.append(f'<figure><img alt="{hero}{title}，{label}首次接触" src="{src}">'
                       f'<figcaption>{label}</figcaption></figure>')
    gap = float(row["torso"])
    delta = float(row["room"])
    return (f'<div class="pair">{"".join(figures)}</div>'
            f'<p><b>{title}</b> · 第 {row["t"]} 步　胸部横向间距 {gap:.2f} 米，显示层拉开 {delta:.2f} 米</p>',
            len(b))


def trial(root, key):
    with (root / f"trial_{key}.jsonl").open(encoding="utf-8-sig") as stream:
        rows = list(map(json.loads,stream))
    if len(rows) != 4:
        raise ValueError("Expected 4 snapshots")
    table = []
    for label,r in zip(["开局","命中后","结算","再试"],rows):
        table.append(f'<tr><th scope="row">{label}</th><td>{r["p2Hp"]}</td><td>{r["precisionP1"]}</td>'
                     f'<td>{r["replyHitsP1"]}</td><td>{r["p1Wins"]}–{r["p2Wins"]}</td></tr>')
    return ('<table><caption>回刃试炼 · Unity 传给手机端的数据格式</caption>'
            '<thead><tr><th>节点</th><th>对方生命</th><th>点御弹刀</th><th>追击命中</th><th>局分</th></tr></thead>'
            '<tbody>'+''.join(table)+'</tbody></table>')


def render(before, after, width):
    labels, panes, rules = [], [], []
    ticks = 0
    for index,(key, hero, technique, advice) in enumerate(FIGHTERS):
        labels.append(f'<input id="r{index}" type="radio" name="hero" {"checked" if not index else ""}>'
                      f'<label for="r{index}">{hero}</label>')
        rules.append(f'#r{index}:checked ~ #f{index}{{display:block}}')
        pane = [f'<article id="f{index}"><h2>{hero}　·　{technique}</h2><p>{advice}</p>']
        for side in (1,-1):
            pair,count=compare(before,after,key,hero,side,width)
            ticks += count
            pane.append(pair)
        panes.append(''.join(pane)+trial(after,key)+'</article>')
    return f'''<!doctype html><html lang="zh-Hans"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>止战之殇 · 交手复盘</title><style>
*{{box-sizing:border-box}}body{{margin:0;background:#0e191e;color:#efe9d9;font:15px/1.55 system-ui,sans-serif}}
main{{max-width:710px;margin:auto;padding:22px 14px}}h1,h2,b,caption{{font-family:serif;color:#f1d29a}}
h1{{font-size:26px;margin:0}}h2{{font-size:19px;margin:18px 0 3px}}p{{margin:5px 0 13px}}article{{display:none}}
input{{position:absolute;opacity:0;width:1px}}label{{display:inline-block;min-height:44px;text-align:center;
padding:11px 0;width:25%;border-bottom:1px solid #536060;cursor:pointer}}
input:focus-visible+label{{outline:3px solid #ffe6a5}}input:checked+label{{background:#f0d097;color:#091b20;font-weight:bold}}
.pair{{display:grid;grid-template-columns:1fr 1fr;gap:4px}}figure{{margin:0;position:relative}}
img{{display:block;width:100%}}figcaption{{position:absolute;left:2px;top:2px;background:#0b141be0;padding:2px 6px}}
table{{border-collapse:collapse;width:100%;text-align:center;font-size:14px;font-variant-numeric:tabular-nums}}
caption{{text-align:left;font-size:17px;margin-top:10px}}td,th{{border-bottom:1px solid #375056;padding:5px 0}}
small{{display:block;color:#b0c1c3;margin-top:15px}}{''.join(rules)}
</style><main><h1>止战之殇　交手复盘</h1>
<p>四人双向自由交手，共 {ticks:,} 个模拟步。招式、站位、生命、架势与碰撞计数逐步一致。</p>
{''.join(labels)}{''.join(panes)}
<small>上下两组分别是两个朝向。每组截取两版 Unity 测试对局的第一次接触，保留相同中心区域。
间距取胸骨在场地横轴上的距离，不能用于判定所有部位是否穿模。</small>
<small>下表来自独立的输入测试。对手出刀，玩家点御后按武器，随后缩短计时检查胜负与重赛。未使用 iPhone 真机。</small>
</main></html>'''


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    for name in ("before", "after", "output"):
        args.add_argument(name,type=Path)
    args.add_argument("--width",default=390,type=int,choices=range(180,411),metavar="180…410")
    opts = args.parse_args()
    opts.output.write_text(render(opts.before,opts.after,opts.width),encoding="utf-8")
