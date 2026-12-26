import re, sys, statistics, glob, os

def parse(path):
    frames=[]; events=[]
    for l in open(path,encoding="utf-8"):
        i=l.find("PTPERF_")
        if i<0: continue
        s=l[i:].strip()
        if s.startswith("PTPERF_FRAME"):
            d=dict(re.findall(r"(\w+)=([0-9.]+)", s))
            frames.append({k: float(v) for k,v in d.items()})
        elif s.startswith("PTPERF_EVENT"):
            name = re.search(r"name=(\w+)", s)
            d=dict(re.findall(r"(\w+)=(-?[0-9.]+)", s))
            ev={k:(float(v) if '.' in v else int(v)) for k,v in d.items()}
            ev["name"] = name.group(1) if name else "?"
            events.append(ev)
    return frames, events

def pct(a,p):
    if not a: return 0.0
    b=sorted(a); idx=min(len(b)-1, max(0, int((len(b)-1)*p+0.999999)))
    return b[idx]

def summarize(path):
    frames,events=parse(path)
    print("==",os.path.basename(path),"frames",len(frames),"events",len(events))
    for key in ("build","raster","total"):
        a=[f[key] for f in frames]
        if a:
            print(f"  FRAME {key}: avg={sum(a)/len(a):.2f} p50={pct(a,.5):.2f} p90={pct(a,.9):.2f} p95={pct(a,.95):.2f} p99={pct(a,.99):.2f} max={max(a):.2f}")
    budgets=[8.33,16.67,33.33]
    for b in budgets:
        over=sum(1 for f in frames if f["build"]>b)
        print(f"  frames build>{b:.2f}ms: {over}/{len(frames)} ({100*over/max(1,len(frames)):.1f}%)")
    # group events by name
    groups={}
    for e in events:
        groups.setdefault(e.get("name"),[]).append(e)
    for name,es in groups.items():
        if name in ("update_render_plan",): continue
        us=[e["us"] for e in es]
        extra=""
        if name in ("paint",):
            v=[int(e.get("vertices",0)) for e in es]
            extra=f" vertices avg={sum(v)/len(v):.0f} max={max(v)}"
        print(f"  EVENT {name}: n={len(es)} avg={sum(us)/len(us)/1000:.2f}ms p50={pct(us,.5)/1000:.2f} p95={pct(us,.95)/1000:.2f} max={max(us)/1000:.2f}{extra}")
    plans=[e["us"] for e in events if e.get("name")=="update_render_plan"]
    if plans: print(f"  EVENT update_render_plan: n={len(plans)} avg={sum(plans)/len(plans)/1000:.3f}ms max={max(plans)/1000:.3f}ms")
    return frames,events

if __name__=="__main__":
    for pat in sys.argv[1:]:
        for p in sorted(glob.glob(pat)):
            summarize(p)
