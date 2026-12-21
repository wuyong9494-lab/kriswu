"""Package the 32 in-engine frames from CaptureCourt and the live posture traces.

Run verify_sparring.py first. Requires Python 3 and ImageMagick 7.
Usage: review_court.py build/sf4-screenshots report.html [width]
"""
import base64
import csv
from html import escape
from pathlib import Path
import subprocess
import sys

if len(sys.argv) not in (3, 4):
    raise SystemExit(__doc__)
root = Path(sys.argv[1]).resolve()
out = Path(sys.argv[2])
width = int(sys.argv[3]) if len(sys.argv)>3 else 435
heroes = [
    ("WuYong", "吴庸", "断潮", "右手立刀守住中线。短斩命中后可以提前转防，落空要等收招。"),
    ("XuXiao", "徐骁", "沉山", "双肩带动重剑下压。挡住重劈也会损失架势，较长的起手给对方留出撤步时间。"),
    ("SunDeng", "孙登", "回澜", "提棍接刃，保留双手握距。贴身时棍根威力较弱，拉开距离后棍梢更有威胁。"),
    ("LiuQuanwei", "刘泉纬", "贴身", "抬肩提起护臂，抓住破绽后短打。命中可夺取架势，退开就能避开近身一击。"),
]
phases=[("block","持防"),("strong","强接"),("reply","反击"),("spar","自由交手")]
def embedded(image):
    payload = subprocess.check_output(["magick",str(image),"-resize",f"{width}x","-strip",
                                       "-quality","69","-define","webp:method=5","webp:-"])
    return 'data:image/webp;base64,' + base64.b64encode(payload).decode('ascii')

def plot(rows, field, ink):
    points=[]
    def y(r):
        return 56-round(int(r[field])*.052,1)
    for i,r in enumerate(rows):
        if i==0 or i==len(rows)-1 or r[field]!=rows[i-1][field] or r[field]!=rows[i+1][field]:
            points.append(f'{400*i/(len(rows)-1):.1f},{y(r):.1f}')
    return f'<polyline points="{" ".join(points)}" stroke="{ink}" fill="none" stroke-width="2"/>'

def options(group, values):
    css, labels, buttons = [],[],[]
    for index, (key,text) in enumerate(values):
        tag=f"{group}{index}"
        css.append(f'#{tag}:checked~main .{tag}{{display:block}}'
                   f'#{tag}:checked~main label[for={tag}]{{background:#efdbb5;color:#231a11}}'
                   f'#{tag}:focus-visible~main label[for={tag}]{{outline:3px solid white;outline-offset:2px}}')
        buttons.append(f'<input id="{tag}" type="radio" name="{group}" {"checked" if not index else ""}>')
        labels.append(f'<label for="{tag}">{text}</label>')
    return ''.join(css),''.join(buttons),'<div class="row">'+''.join(labels)+'</div>'

a,b,c=options('hero',[(h,n) for h,n,_,_ in heroes])
d,e,f=options('frame',phases)
pages=[]
for index,(hero,name,art,body) in enumerate(heroes):
    with (root/f'spar_{hero}.csv').open() as src:
        battles=list(csv.DictReader(src))
    cols=[]
    for side in (1,-1):
        frames=[]
        direction='朝右' if side>0 else '朝左'
        for order,(test,title) in enumerate(phases):
            if test=='spar':
                path=root/f'spar_{hero}_{side}.jpg'
            elif test=='block' and hero=='WuYong':
                path=root/f"live_{'R' if side>0 else 'L'}_block_14.jpg"
            else:
                path,=root.glob(f'match_{hero}_{side}_{test}_*.jpg')
            frames.append(f'<img class="frame frame{order}" width="640" height="360" '
                          f'src="{embedded(path)}" alt="{name}{direction} · {title}">')
        rows=[r for r in battles if int(r["side"])==side]
        defender="孙登" if hero=="XuXiao" else "徐骁"
        hp_before=int(rows[0]['otherhp'])
        damage=hp_before-int(rows[-1]['otherhp'])
        taken=int(rows[0]['hp'])-int(rows[-1]['hp'])
        cols.append(f'''<article>
          <div class="versus"><strong>{name}　{direction}</strong><span>对阵　{defender}</span></div>
          {''.join(frames)}
          <div class="read"><b>自由交手</b>　{len(rows)} 帧　·　造成 {damage} 伤害　·　承受 {taken} 伤害</div>
          <svg role="img" aria-label="{direction}自由交手中的双方剩余架势" viewBox="0 0 400 60">
          <path stroke="#42505a" d="M0 4H400M0 56H400"/><path stroke="#9d7c5e" stroke-dasharray="3 4" d="M0 42.48H400"/>
          {plot(rows,"otherposture","#cc967e")}{plot(rows,"posture","#81e1d5")}
          </svg></article>''')
    pages.append(f'''<section class="hero hero{index}">
        <h2>{name}<em>／</em>{art}</h2><p>{escape(body)}</p><div class="pair">{''.join(cols)}</div></section>''')

html='''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>止战之殇 · 四人试招</title><style>
*{box-sizing:border-box}body{margin:0;background:radial-gradient(ellipse at 20% 0%,#202e34,#0d1419 68%);color:#f9ecd2;font:16px/1.55 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;min-height:100vh}
main{margin:auto;max-width:1040px;padding:clamp(14px,3vw,36px)}
header,.versus{display:flex;align-items:baseline;justify-content:space-between;gap:10px;flex-wrap:wrap}
h1,h2{font-family:"Songti SC","Noto Serif CJK SC",serif;margin:0;letter-spacing:.1em}h1{font-size:clamp(26px,4vw,40px)}
h2{font-size:23px;margin-top:18px}em{color:#b99a6c;margin:0 .35em}span,p,footer{color:#bfced1}p{margin:.3em 0 1em}
header{border-bottom:1px solid #6a5945;padding-bottom:15px;margin-bottom:18px}header span{font-size:14px;color:#dfbe8a}
input{position:absolute;width:1px;height:1px;clip-path:inset(100%)}label{padding:10px 1px;min-height:44px;background:#1f3038;border:1px solid #3c5057;border-radius:5px;cursor:pointer;text-align:center;white-space:nowrap;font-size:clamp(13px,3.5vw,16px)}
.row{display:grid;grid-template-columns:repeat(4,1fr);gap:6px;margin:7px 0}.row+.row label{background:#101c21}
.pair{display:grid;grid-template-columns:1fr 1fr;gap:20px}article{min-width:0}
.versus{font-size:14px;border-top:1px solid #46565b;padding:10px 0}.read{font-size:13px;color:#bfced1;padding:12px 0 4px}
img,svg{width:100%;height:auto;display:block}.frame,.hero{display:none}
b{color:#efdbb5}.p1{color:#81e1d5}.p2{color:#e8af95}footer{font-size:13px;margin-top:20px;border-top:1px solid #45545a;padding-top:12px}
@media(max-width:640px){.pair{grid-template-columns:1fr}p{font-size:14px}svg{max-height:66px}}
''' + a+d+'''</style><body>'''+b+e+'''<main>
<header><h1>止战之殇</h1><span>四人试招　／　Unity 对局记录</span></header>'''+c+f+''.join(pages)+'''
<footer><span class="p1">━ 本方剩余架势</span>　<span class="p2">━ 对手剩余架势</span>　虚线为 26% 警戒线。
<p>持防、强接、反击使用固定输入。吴庸持防取接触前的立刀帧，其余三人取接触帧。自由交手展示本轮电脑对战中记录的首次接触，图表和伤害始终取自这场自由交手。每列是独立回合，朝向以开局为准。画面为实战引擎测试截图，不含 iOS 操作层。</p></footer></main></body></html>'''
out.write_text(html,encoding="utf-8")
print(out,out.stat().st_size)
