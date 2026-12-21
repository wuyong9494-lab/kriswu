#!/usr/bin/env python3
"""Headless Wu display-rig regression test. Python 3.9+, no engine or packages."""
from bisect import bisect_right
from math import acos, atan2, ceil, degrees, dist, isfinite, sin, sqrt
from pathlib import Path
from struct import unpack_from
import argparse
import json

# Only this character's measured blade point and signed local axes are applicable.
TIP = (.25410942, -.00332878, -1.54549954)
ARM, ELBOW, HAND, ROLL, SWORD = ('WuView_' + n for n in
    ('arm_r', 'forearm_r', 'hand_r', 'forearm_twist_r', 'weapon_r'))
ATTACKS = set('light1 light2 heavy skill2 finisher weapon_forward weapon_up weapon_down weapon_back shogun_despotism shogun_fierce'.split())
FITTED = ATTACKS | set('idle walk backstep heavy_charge jump throw skill1 kick_up ultimate guard hit hit_head hit_low dash_back dash_forward victory kick kick_forward kick_back kick_down'.split())


def plus(a, b):
    return tuple(x+y for x, y in zip(a, b))


def dot(a, b):
    return sum(x*y for x, y in zip(a, b))


def unit(q):
    length = sqrt(dot(q, q))
    return tuple(x / length for x in q)


def angle(a, b):
    return degrees(2 * acos(min(1, abs(dot(unit(a), unit(b))))))


def lerp(a, b, t, rotation):
    u, v = 1-t, t
    if rotation:
        d = dot(a, b)
        if abs(d) < .9995:
            theta = acos(abs(d))
            u, v = sin(u*theta)/sin(theta), sin(v*theta)/sin(theta)
        if d < 0:
            v = -v
    q = tuple(u*x + v*y for x, y in zip(a, b))
    return unit(q) if rotation else q


def rotate(q, p):
    x,y,z,w = q
    a,b,c = p
    i,j,k = 2*(y*c-z*b), 2*(z*a-x*c), 2*(x*b-y*a)
    return (a+w*i+y*k-z*j, b+w*j+z*i-x*k, c+w*k+x*j-y*i)


def twist(q):
    return (degrees(2*atan2(q[1], q[3]))+180) % 360 - 180


class Rig:
    def __init__(self, path):
        self.binary = path.read_bytes()
        size, = unpack_from('<I', self.binary, 12)
        self.start = 28 + size
        self.data = json.loads(self.binary[20:20+size])
        self.nodes = self.data['nodes']
        self.names = {n.get('name'): i for i,n in enumerate(self.nodes)}
        self.parent = {i:p for p,n in enumerate(self.nodes) for i in n.get('children', [])}
        self.clips = {a['name']:a for a in self.data['animations']}

    def floats(self, i):
        a = self.data['accessors'][i]
        if a['componentType'] != 5126 or 'sparse' in a:
            raise ValueError('Expected dense float animation data')
        width = dict(SCALAR=1, VEC3=3, VEC4=4)[a['type']]
        view = self.data['bufferViews'][a['bufferView']]
        offset = self.start + view.get('byteOffset', 0) + a.get('byteOffset', 0)
        stride = view.get('byteStride', width*4)
        values = [unpack_from('<'+'f'*width, self.binary, offset+j*stride) for j in range(a['count'])]
        if not all(isfinite(x) for q in values for x in q):
            raise ValueError('Non-finite animation sample')
        return values

    def sampler(self, name):
        clip = self.clips[name]
        tracks = {}
        for channel in clip['channels']:
            idx, prop = channel['target']['node'], channel['target']['path']
            if idx not in self.chain:
                continue
            s = clip['samplers'][channel['sampler']]
            if s.get('interpolation','LINEAR') != 'LINEAR':
                raise ValueError('Expected linear/slerp keys in ' + name)
            times = [v[0] for v in self.floats(s['input'])]
            values = self.floats(s['output'])
            if len(times) != len(values) or any(l >= r for l,r in zip(times,times[1:])):
                raise ValueError('Invalid animation times in ' + name)
            tracks[idx,prop] = times, values
        def read(idx,prop,t,default):
            if (idx,prop) not in tracks:
                return self.nodes[idx].get(prop, default)
            times, values = tracks[idx,prop]
            j = bisect_right(times,t)
            if not j or j == len(times):
                return values[0 if not j else -1]
            f = (t-times[j-1])/(times[j]-times[j-1])
            return lerp(values[j-1],values[j],f,prop=='rotation')
        def sample(t):
            return {i:(read(i,'translation',t,(0,0,0)),unit(read(i,'rotation',t,(0,0,0,1))),
                       read(i,'scale',t,(1,1,1))) for i in self.chain}
        return sample, tracks


def check(path, allow_public=False):
    rig = Rig(path)
    meta = json.loads(path.with_suffix('.json').read_text())
    if allow_public and ARM not in rig.names and 'wuView' not in meta:
        return dict(skipped='Public fallback has no separate Wu display skeleton', errors={})
    a,e,w,r,b = (rig.names[n] for n in (ARM,ELBOW,HAND,ROLL,SWORD))
    if [rig.parent[i] for i in (b,w,e,r)] != [w,e,a,e]:
        raise ValueError('Detached weapon or unexpected elbow hierarchy')
    chain = [b]
    while chain[-1] in rig.parent:
        chain.append(rig.parent[chain[-1]])
    rig.chain = chain+[r]
    if not FITTED <= rig.clips.keys() or not ATTACKS <= meta['wuView'].keys():
        raise ValueError('Missing required Wu action')
    errors, report, poses, clips = {}, {}, {}, {}
    def fail(reason, at=0):
        key = name + '/' + reason
        entry = errors.setdefault(key, dict(firstSecond=round(at,5),count=0))
        entry['count'] += 1
    def point(pose,idx,offset=(0,0,0)):
        while True:
            tr,q,sc = pose[idx]
            offset = plus(tr, rotate(q, tuple(x*y for x,y in zip(offset,sc))))
            if idx not in rig.parent:
                return offset
            idx = rig.parent[idx]

    grip = None
    for name in sorted(rig.clips):
        get, tracks = rig.sampler(name)
        keys = tracks[a,'rotation'][0]
        length = keys[-1]
        clips[name] = get, length
        n = ceil(length*120)
        times = sorted(set(keys+[length*j/n for j in range(n+1)]))
        if name in ATTACKS:
            data = meta['wuView'][name]
            if 'rootArm' in data:
                fail('root-space arm override')
            for joint in (a,e,w,r):
                flat = [x for q in tracks[joint,'rotation'][1] for x in q]
                expected = data[rig.nodes[joint]['name'][7:]]
                if len(flat) != len(expected) or any(abs(x-y)>1e-6 for x,y in zip(flat,expected)):
                    fail('runtime/local track mismatch')
        raised, rear, twists, flexions = [], [], [], []
        for t in times:
            pose = get(t)
            shoulder, hand, tip = point(pose,a), point(pose,w), point(pose,b,TIP)
            arm, fore, palm, half = (pose[i][1] for i in (a,e,w,r))
            height = tip[1]-hand[1]
            if shoulder[1] >= .9 and hand[1] > shoulder[1]+.08:
                raised.append(height)
                if height < .05:
                    fail('high hand with dropped point', t)
            if grip is None:
                grip = pose[b]
            if dist(grip[0],pose[b][0])>.0001 or angle(grip[1],pose[b][1])>.05 or dist(grip[2],pose[b][2])>.0001:
                fail('weapon slipped',t)
            if name not in FITTED:
                continue
            # Signed elbow bend, independent of camera yaw. Swing and axial roll
            # must be checked separately: a straight wrist can still be inverted.
            x,y,z = rotate(fore,(0,-1,0))
            bend = degrees(acos(max(-1,min(1,-y))))
            wrist = degrees(acos(max(-1,min(1,-rotate(palm,(0,-1,0))[1]))))
            twists.append(abs(twist(arm)))
            flexions.append(wrist)
            if hand[2] < shoulder[2]-.18:
                rear.append(twists[-1])
            if twists[-1]>80:
                fail('upper arm twist',t)
            if not 19 <= bend <= 100 or -.925*z+.38*x < .28 or abs(twist(fore))>36:
                fail('elbow axis',t)
            if wrist>32 or not -55<=twist(palm)<=86 or abs(twist(half)-(twist(palm)-25)*.5)>3:
                fail('wrist or twist distribution',t)
            if name=='idle' and (height>=0 or tip[2]>=hand[2] or hand[2]>=shoulder[2]-.18):
                fail('rear resting stance lost',t)
        if name=='heavy_charge':
            held = get(length*.92)
            root, hand, tip = point(held,a),point(held,w),point(held,b,TIP)
            if hand[1]-root[1]<.22 or tip[1]-hand[1]<.25 or point(held,e)[1]>=hand[1]:
                fail('charge apex',length*.92)
            poses['held'] = held
        poses[name] = get(0),get(length)
        report[name] = dict(samples=len(times),raised=len(raised),minRaisedTipM=min(raised,default=None),
                            maxArmTwistDeg=max(twists,default=None),rearSamples=len(rear),
                            peakRearTwistDeg=max(rear,default=None),peakWristDeg=max(flexions,default=None))
    name = 'charge_to_heavy'
    hold, start = poses['held'],poses['heavy'][0]
    delta = {rig.nodes[j]['name']:angle(hold[j][1],start[j][1]) for j in (a,e,w,r)}
    if max(delta.values())>30:
        fail('arm snap')
    for j in range(21):
        pose = {i:tuple(lerp(x,y,j/20,k==1) for k,(x,y) in enumerate(zip(hold[i],start[i]))) for i in rig.chain}
        if point(pose,b,TIP)[1] < point(pose,w)[1]+.05:
            fail('point drops in release')
    def pose_at(k, phase):
        sampler, length = clips[k]
        return sampler(phase*length)

    def mix(old, new, t):
        return {i:tuple(lerp(x,y,t,idx==1) for idx,(x,y) in enumerate(zip(old[i],new[i]))) for i in rig.chain}

    # Normalised local joint blends. Sample every charge tick, covering early
    # release, cancellation, first recoil and both dash entry phases.
    transitions = {}
    tests = [('heavy',0),('idle',0),('hit',.14),('dash_forward',.05),('dash_back',.05)]
    for target, phase in tests:
        name = 'charge_to_' + target
        dest = pose_at(target,phase)
        high = []
        for tick in range(1,35):
            prev = pose_at('heavy_charge',.92*tick/34)
            for j in range(25):
                pose = mix(prev,dest,j/24)
                hand, tip = point(pose,w),point(pose,b,TIP)
                if hand[1] > point(pose,a)[1]+.08:
                    high.append(tip[1]-hand[1])
                    if high[-1] < .05:
                        fail('dropped point in blend',tick/60)
                if tip[1] < .025 or abs(twist(pose[a][1])) > 80:
                    fail('floor or twist in blend',tick/60)
        transitions[name] = dict(samples=34*25,minRaisedTipM=min(high,default=None))
    # Test the whole return arc. Plausible endpoints alone can hide a blade
    # crossing the floor when torso and arm rotate in opposite directions.
    for source in sorted(ATTACKS | {'guard','walk','hit','hit_low','hit_head'}):
        name = source+'_to_idle'
        start = pose_at(source,.055 if source=='guard' else 1)
        end = poses['idle'][0]
        path_points = []
        for j in range(41):
            pose = mix(start,end,j/40)
            tip = point(pose,b,TIP)
            path_points.append(tip)
            if tip[1] < .025 or abs(twist(pose[a][1]))>80:
                fail('floor or twist in return')
        span = sum(dist(l,r) for l,r in zip(path_points,path_points[1:]))
        if span > 4.8:
            fail('return arc too long')
        transitions[name] = dict(samples=41,minTipY=min(x[1] for x in path_points),travelM=span)
    return dict(transitions=transitions,blendSamples=sum(x['samples'] for x in transitions.values()),
                clips=len(report),samples=sum(x['samples'] for x in report.values()),
                raised=sum(x['raised'] for x in report.values()), moves=report,
                heldTipAboveHandM=point(hold,b,TIP)[1]-point(hold,w)[1],
                releaseJointDeltaDeg=delta,errors=errors)


if __name__=='__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('glb',type=Path)
    parser.add_argument('--allow-public',action='store_true')
    parser.add_argument('--report',type=Path)
    args=parser.parse_args()
    result=check(args.glb,args.allow_public)
    if args.report:
        args.report.write_text(json.dumps(result,indent=2)+'\n')
    print(json.dumps({k:v for k,v in result.items() if k not in ('moves','transitions')},indent=2))
    raise SystemExit(1 if result['errors'] else 0)
