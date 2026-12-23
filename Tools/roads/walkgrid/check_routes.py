"""Wall check of drawn routes anywhere: per route, a 2-yd field of its box (gen_walkgrid.py --fine
only) and cross.py on it (walls crossed and walled areas changed, old vs new).
    py check_routes.py <routes.jsonl> <work dir> [--map 0]"""
import json, os, subprocess, sys
routes, work = sys.argv[1], sys.argv[2]
cid = sys.argv[sys.argv.index("--map") + 1] if "--map" in sys.argv else "0"
HERE = os.path.dirname(os.path.abspath(__file__))
os.makedirs(work, exist_ok=True)
for i, l in enumerate(open(routes)):
    R = json.loads(l)
    pts = (R["old"] or []) + (R["new"] or [])
    if not pts:
        print("%-30s no paths" % R["name"]); continue
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    box = (min(xs) - 40, max(xs) + 40, min(ys) - 40, max(ys) + 40)
    d = os.path.join(work, "r%d" % i)
    os.makedirs(d, exist_ok=True)
    one = os.path.join(d, "route.jsonl")
    open(one, "w").write(l)
    bs = "%.0f,%.0f,%.0f,%.0f" % box
    subprocess.run([sys.executable, os.path.join(HERE, "gen_walkgrid.py"), "--box=" + bs, "--out", d, "--map", cid],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    big = (box[1] - box[0]) * (box[3] - box[2]) > 2400 * 2400
    args = [sys.executable, os.path.join(HERE, "cross.py"), d, one, "--box=" + bs] + (["--no-areas"] if big else [])
    out = subprocess.run(args, capture_output=True, text=True).stdout.strip().splitlines()
    print((out[-1] if out else R["name"] + " check failed") + ("   (areas not counted: big box)" if big else ""), flush=True)
