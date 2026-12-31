#!/usr/bin/env python3
"""Fit the existing Wu portrait's open cervical edge to the neck in the staged private GLB.

No image, expression, bone, helmet, weapon or animation tracks are re-exported.
Only accepts the pinned rig. Runs after unpack, before importing into either engine.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct

PINS = {
    "d08d9f98d8ae465bafed7a4942db389337bd340e2f22dc5ac595e131f324b32b",
    "c0f84a67bda0c0b157391f67b64c6bc404f7cc12750ed0e51008d8fba9999f94",
}
VERSION = "cervical-ring-1"


def smooth(x):
    x = min(1., max(0., x))
    return x*x*(3.-2.*x)


def unit(v):
    n = math.sqrt(sum(x*x for x in v))
    return tuple(x/n for x in v)


def fit(source, dest):
    original = source.read_bytes()
    size = struct.unpack_from("<I", original, 12)[0]
    doc = json.loads(original[20:20+size])
    if doc["asset"].get("extras", {}).get("wuNeck") == VERSION:
        if source != dest:
            dest.write_bytes(original)
        return
    if hashlib.sha256(original).hexdigest() not in PINS:
        raise ValueError("Unrecognised Wu rig. Refit to its own cervical edge before staging.")
    blob = bytearray(original[28+size:])

    def location(key):
        a = doc["accessors"][key]
        view = doc["bufferViews"][a["bufferView"]]
        row = struct.Struct("<" + {"SCALAR":"1","VEC2":"2","VEC3":"3","VEC4":"4"}[a["type"]]
                            + {5126:"f",5123:"H",5121:"B"}[a["componentType"]])
        assert view.get("byteStride",row.size) == row.size
        return a, row, view.get("byteOffset",0) + a.get("byteOffset",0)

    def read(key):
        a, row, offset = location(key)
        return list(row.iter_unpack(blob[offset:offset+row.size*a["count"]]))

    def write(key, values):
        a, row, offset = location(key)
        assert len(values) <= a["count"]
        a["count"] = len(values)
        for i, v in enumerate(values):
            row.pack_into(blob, offset+i*row.size, *v)
        if "min" in a or "max" in a:
            stored = read(key)
            a["min"] = list(map(min, zip(*stored)))
            a["max"] = list(map(max, zip(*stored)))

    head, neck = (m["primitives"][0] for m in doc["meshes"][:2])
    h, n = head["attributes"], neck["attributes"]
    old = read(h["POSITION"])
    hp, hn, hj, hw = (read(h[k]) for k in ("POSITION","NORMAL","JOINTS_0","WEIGHTS_0"))
    # Widen only the occipital transition below the hairline. Keep chin, jaw,
    # ears and every vertex on the facial side at the author's exact positions.
    changed = []
    for i, (x,y,z) in enumerate(old):
        if y >= 1.715 or z >= -.034:
            continue
        rear = smooth((-.034-z)/.032)
        falloff = smooth((1.715-y)/.077)
        shift = (.0235*falloff + .006*math.sin(math.pi*falloff))*rear
        hp[i] = (x*(1.+.12*falloff*rear), y, z-shift)
        changed.append(i)
    # The open border has 23 distinct points, but 33 UV-split vertex copies.
    by_position = {v:i for i,v in enumerate(old) if v[1] < 1.6382}
    ring = sorted(by_position.values(), key=lambda i: math.atan2(old[i][2]+.034, old[i][0]))
    assert len(ring)==23 and all(hj[i][:2]==(4,3) for i in ring)
    indices = [a[0] for a in read(head["indices"])]
    edges = {frozenset((old[i], old[j])) for k in range(0,len(indices),3)
             for i,j in zip(indices[k:k+3], indices[k+1:k+3]+[indices[k]])
             if old[i] in by_position and old[j] in by_position}
    assert len(edges)==23
    assert all(frozenset((old[i],old[j])) in edges for i,j in zip(ring,ring[1:]+ring[:1]))
    # Transform smoothed normals with the inverse transpose of the local bend.
    for i in changed:
        x,y,z = old[i]
        a,b,c = hn[i]
        t = min(1., (1.715-y)/.077)
        u = min(1., (-.034-z)/.032)
        f,r = smooth(t),smooth(u)
        dy = -6*t*(1-t)/.077
        dz = -6*u*(1-u)/.032
        bow = .0235*f + .006*math.sin(math.pi*f)
        slope = (.0235+.006*math.pi*math.cos(math.pi*f))*dy
        nx = a/(1+.12*f*r)
        nz = (c - nx*x*.12*f*dz)/(1-bow*dz)
        hn[i] = unit((nx, b-nx*x*.12*dy*r+nz*slope*r, nz))

    # Skin both copies of each seam vertex identically. Below the seam, transfer
    # rotation from skull to neck and chest. A recessed upper liner remains
    # inside the helmet when the portrait is hidden by the existing toggle.
    ring.append(ring[0])
    cols = len(ring)
    np, nn, nj, nw, uv, faces = [], [], [], [], [], []
    for row in range(11):
        for col,i in enumerate(ring):
            x,y,z = hp[i]
            angle = math.atan2(old[i][2]+.034, old[i][0])
            if row < 7:
                t = row/7.
                # A low, oval base under the cuirass, narrowing near the ears.
                m = smooth(t)
                pos = ((.068-.012*t)*math.cos(angle)*(1-m)+x*m,
                       1.50+(y-1.50)*t,
                       (-.047+.065*math.sin(angle))*(1-m)+z*m)
                joint = (4,3,2,0)
                skull = .85*smooth((t-.2)/.8)
                chest = .80*(1-smooth(t/.78))
                weight = (skull, 1-skull-chest, chest, 0.)
            elif row == 7:
                pos, joint, weight = hp[i], hj[i], hw[i]
            else:
                f = (row-7)/3.
                pos = (x*(1-.41*f), y+.082*f, -.046+(z+.046)*(1-.44*f))
                joint, weight = hj[i], hw[i]
            np.append(pos)
            nj.append(joint)
            nw.append(weight)
            uv.append(((angle+math.pi)/(2*math.pi) if col<cols-1 else 1.,1-row*.1))
            if row<10 and col<cols-1:
                k = row*cols+col
                faces.extend((k,k+cols,k+1,k+1,k+cols,k+cols+1))
    for row in range(11):
        for col,i in enumerate(ring):
            a = np[row*cols+(col-1)%(cols-1)]
            b = np[row*cols+(col+1)%(cols-1)]
            c = np[min(10,row+1)*cols+col]
            d = np[max(0,row-1)*cols+col]
            nc = unit((b[2]-a[2],0.,a[0]-b[0]))
            slope = ((d[0]-c[0])*nc[0]+(d[2]-c[2])*nc[2])/(c[1]-d[1])
            nn.append(hn[i] if row==7 else unit((nc[0],slope,nc[2])))
    write(h["POSITION"],hp)
    write(h["NORMAL"],hn)
    for key, data in zip(("POSITION","NORMAL","JOINTS_0","WEIGHTS_0","TEXCOORD_0"),(np,nn,nj,nw,uv)):
        write(n[key], data)
    write(neck["indices"],[(i,) for i in faces])
    # Every UV duplicate must follow the same joint blend, not just the
    # representative chosen when ordering the ring. Both use the same skin.
    seam = {old[i]: j for j, i in enumerate(ring[:-1])}
    copies = [(i, seam[v]) for i, v in enumerate(old) if v in seam]
    assert len(copies) == 33
    skins = [node["skin"] for node in doc["nodes"] if node.get("mesh") in (0, 1)]
    assert len(skins) == 2 and skins[0] == skins[1]
    for key in ("POSITION","NORMAL","JOINTS_0","WEIGHTS_0"):
        top, bottom = read(h[key]),read(n[key])
        assert all(top[i] == bottom[7*cols+j] for i,j in copies)
        assert bottom[7*cols] == bottom[8*cols-1]
    assert all(abs(sum(r)-1)<1e-6 and min(r)>=0 for r in read(n["WEIGHTS_0"]))
    assert max(faces)<len(np)
    doc["asset"].setdefault("extras",{})["wuNeck"] = VERSION
    json_data = json.dumps(doc, separators=(",",":"), ensure_ascii=False).encode()
    json_data += b" "*(-len(json_data)%4)
    out = struct.pack("<4sIII4s",b"glTF",2,28+len(json_data)+len(blob),len(json_data),b"JSON")
    out += json_data + struct.pack("<I4s",len(blob),b"BIN\0") + blob
    dest.write_bytes(out)
    print("Wu nape:",len(changed),"posterior verts, 23 matched edges, 0 mismatched skin weights,",hashlib.sha256(out).hexdigest())


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("source",type=Path)
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    fit(args.source,args.out or args.source)
