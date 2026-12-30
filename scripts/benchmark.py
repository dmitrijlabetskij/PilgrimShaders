#!/usr/bin/env python3
"""Measure shader passes with offline synthetic scenes on an EGL device."""
import argparse
import csv
import hashlib
import json
import math
import statistics
import struct
import time
import zlib
from pathlib import Path

from bench import gpu
from bench.cases import CASES
from bench.pipeline import Pack, Pipeline, TOGGLES, config
from validate_shaders import ROOT, SHADERS_DIR

median = statistics.median


def digest(paths):
    h = hashlib.sha256()
    for path in sorted(paths):
        if path.is_file():
            h.update(str(path.relative_to(ROOT)).encode())
            h.update(path.read_bytes())
    return h.hexdigest()


def png(path, size, pixels):
    def chunk(tag, data):
        return struct.pack(">I",len(data))+tag+data+struct.pack(">I",zlib.crc32(tag+data))
    w,h = size
    rows = b"".join(b"\0"+pixels[i*w*4:(i+1)*w*4] for i in reversed(range(h)))
    header = struct.pack(">2I5B",w,h,8,6,0,0,0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR",header)
                     + chunk(b"IDAT",zlib.compress(rows,2)) + chunk(b"IEND",b""))


def stats(samples):
    mid = median(samples)
    return dict(median_ms=mid, p95_ms=sorted(samples)[math.ceil(.95*len(samples))-1],
                mad_ms=median(abs(x-mid) for x in samples))


def summarize(rows, pixels):
    stages = {name: stats([row[name] for row in rows]) for name in rows[0]}
    return dict(total=stats([sum(row.values()) for row in rows]), passes=stages,
                sha256=hashlib.sha256(pixels).hexdigest(), samples_ms=rows)


def run(case, args, current, reference):
    settings = {"B":case.variant}
    if reference:
        settings["A"] = case.variant
    elif case.group != "scene":
        settings["A"] = case.base
    pipelines = {k: Pipeline(reference if k=="A" and reference else current,
                             case.scene, s, args.size) for k,s in settings.items()}
    keys = sorted(settings)
    rows = {k:[] for k in keys}
    pixels = {}
    try:
        # Warm up both linked programs and persistent image state. Interleave
        # variants in AB/BA order. Only wait after submitting a batch.
        for start,end in ((0,args.warmup), (args.warmup,args.warmup+args.samples)):
            pending = []
            for frame in range(start,end):
                for key in (keys if frame%2==0 else keys[::-1]):
                    timer = gpu.Timers()
                    pipelines[key].frame(timer,frame)
                    pending.append((key,timer))
                if len(pending)>=16 or frame==end-1:
                    for key,timer in pending:
                        data = timer.resolve()
                        if start:
                            rows[key].append(data)
                    pending.clear()
        for key,pipeline in pipelines.items():
            pixels[key] = pipeline.tex["result"].pixels()
            if args.images:
                png(args.out/f"{case.name}-{key}.png",args.size,pixels[key])
    finally:
        for pipeline in pipelines.values():
            pipeline.close()
    result = dict(scene=case.scene, group=case.group, settings=settings,
                  options={k:pipeline.options for k,pipeline in pipelines.items()})
    for k in keys:
        result[k] = summarize(rows[k],pixels[k])
    if "A" in settings:
        result["delta"] = stats([sum(b.values())-sum(a.values()) for a,b in zip(rows["A"],rows["B"])])
        result["changed_pixels"] = sum(x!=y for x,y in zip(memoryview(pixels["A"]).cast("I"),
                                                           memoryview(pixels["B"]).cast("I")))
        # Zero visible change is desirable only for a cache comparison.
        same = result["changed_pixels"] == 0
        if reference:
            result["visual_check"] = "same" if same else "changed"
        elif case.name in {"cache", "cache_motion"}:
            result["visual_check"] = "ok" if same else "cache mismatch"
        else:
            result["visual_check"] = "no pixel change" if same else "ok"
    return result


def write_report(report, out, baseline):
    with (out/"summary.csv").open("w", newline="") as file:
        writer=csv.writer(file)
        writer.writerow(["case","group","scene","A_ms","B_ms","B_p95_ms","B_mad_ms",
                         "paired_delta_ms","delta_mad_ms","changed_pixels","visual_check",
                         "B_vs_baseline_ms","same_image_as_baseline"])
        for name,r in report["cases"].items():
            b=r["B"]["total"]
            delta=r.get("delta",{})
            writer.writerow([name,r["group"],r["scene"],
                            r.get("A",{}).get("total",{}).get("median_ms",""),
                            b["median_ms"],b["p95_ms"],b["mad_ms"],delta.get("median_ms",""),
                            delta.get("mad_ms",""),r.get("changed_pixels",""),
                            r.get("visual_check",""),r.get("vs_baseline_ms",""),
                            r.get("same_image_as_baseline","")])
    (out/"report.json").write_text(json.dumps(report,indent=2)+"\n")
    with (out/"passes.csv").open("w",newline="") as file:
        writer=csv.writer(file)
        writer.writerow(["case","variant","pass","median_ms","p95_ms","mad_ms","vs_baseline_ms"])
        for name,r in report["cases"].items():
            for key in ("A","B"):
                if key not in r:
                    continue
                prev=baseline.get(name,{}).get(key,{})
                for stage,s in {"total":r[key]["total"],**r[key]["passes"]}.items():
                    before=prev.get("total") if stage=="total" else prev.get("passes",{}).get(stage)
                    diff=s["median_ms"]-before["median_ms"] if before else ""
                    writer.writerow([name,key,stage,s["median_ms"],s["p95_ms"],s["mad_ms"],diff])


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--suite",choices=["all","single","combo","scene"],default="all")
    parser.add_argument("--cases",help="comma-separated case names")
    parser.add_argument("--size",default="1280x720")
    parser.add_argument("--samples",type=int,default=60)
    parser.add_argument("--warmup",type=int,default=12)
    parser.add_argument("--software",action="store_true",help="explicit CPU smoke test only")
    parser.add_argument("--images",action="store_true",help="save last frame as PNG")
    compare=parser.add_mutually_exclusive_group()
    compare.add_argument("--reference",type=Path,help="interleave a compatible ZIP or source tree (A) with the working copy (B)")
    compare.add_argument("--baseline",type=Path,help="prior report.json from the same benchmark and GPU")
    parser.add_argument("--out",type=Path)
    args=parser.parse_args()
    try:
        w,h=map(int,args.size.split("x"))
        if min(w,h)<32 or max(w,h)>8192 or w%2 or h%2:
            raise ValueError
        args.size=(w,h)
    except ValueError:
        parser.error("Expected even dimensions between 32 and 8192, e.g. 1280x720")
    if args.samples<2 or args.warmup<1:
        parser.error("Use at least two samples and one warmup frame")
    tested = {k for case in CASES if case.group=="single"
              for k,value in config(case.variant).items() if config(case.base)[k] != value}
    if TOGGLES - tested:
        parser.error(f"Missing individual effect tests: {TOGGLES - tested}")
    requested=set(args.cases.split(",")) if args.cases else set()
    cases=[c for c in CASES if args.suite in ("all",c.group) and (not requested or c.name in requested)]
    if not cases or requested-set(c.name for c in cases):
        parser.error("Unknown case or incompatible suite. See --list")
    if args.list:
        for case in cases:
            print(f"{case.group:7} {case.name:20} {case.scene:13} {case.base or '-'} -> +{case.change}")
        return
    current=Pack(SHADERS_DIR)
    reference=Pack(args.reference) if args.reference else None
    device=gpu.context(args.software)
    print(device,flush=True)
    if args.software:
        print("CPU SMOKE TEST ONLY. Timings are not hardware measurements.")
    scripts=ROOT/"scripts"
    meta=dict(device=device,size=list(args.size),samples=args.samples,warmup=args.warmup,
              harness=digest([scripts/"benchmark.py",scripts/"validate_shaders.py",*(scripts/"bench").glob("*.py")]),
              shaders=current.digest,format=2,mode="revision" if reference else "effects")
    if reference:
        meta["reference"]=reference.digest
    baseline={}
    if args.baseline:
        prev=json.loads(args.baseline.read_text())
        for key in ("device","size","samples","warmup","harness","format","mode"):
            if prev["meta"][key]!=meta[key]:
                parser.error(f"Incompatible baseline: {key}")
        baseline=prev["cases"]
        if any(case.name not in baseline for case in cases):
            parser.error("Baseline missing requested cases")
        meta["baseline"]=prev["meta"]["shaders"]
    args.out=args.out or ROOT/"dist"/"bench"/time.strftime("%Y%m%d-%H%M%S")
    args.out.mkdir(parents=True,exist_ok=True)
    if (args.out/"report.json").exists():
        parser.error("Report already exists. Choose a new --out directory")
    report={"meta":meta,"cases":{}}
    print("case                  B median     p95    B-A paired   changed pixels   B vs baseline (ms)")
    for case in cases:
        r=run(case,args,current,reference)
        report["cases"][case.name]=r
        b=r["B"]["total"]
        diff=""
        if baseline:
            change=b["median_ms"]-baseline[case.name]["B"]["total"]["median_ms"]
            r["vs_baseline_ms"]=change
            r["same_image_as_baseline"]=r["B"]["sha256"]==baseline[case.name]["B"]["sha256"]
            diff=f"{change:+.4f}"
        delta=f'{r["delta"]["median_ms"]:+.4f}' if "A" in r else "-"
        count=r.get("changed_pixels","-")
        print(f'{case.name:21} {b["median_ms"]:8.4f} {b["p95_ms"]:8.4f} {delta:>10} {count:>15} {diff:>13}',flush=True)
    if not reference and {"contact","pcss","shadow_pair"} <= report["cases"].keys():
        interaction = report["cases"]["shadow_pair"]["delta"]["median_ms"] - sum(
            report["cases"][name]["delta"]["median_ms"] for name in ("contact","pcss"))
        report["shadow_interaction_ms"] = interaction
        print(f"PCSS + contact shadows, joint delta minus separate deltas: {interaction:+.4f} ms")
    write_report(report,args.out,baseline)
    for name,row in report["cases"].items():
        if row.get("visual_check","ok") in ("cache mismatch","no pixel change"):
            print(f"CHECK {name} - {row['visual_check']}")
    print(args.out)


if __name__=="__main__":
    main()
