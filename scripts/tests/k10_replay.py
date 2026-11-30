#!/usr/bin/env python3
"""k10_replay — 测试用回放驱动：按日期切片，逐日喂给 k10-watch.py。

k10-watch.py 本身不按 K10_TODAY 过滤 scores.tsv 的行（K10_TODAY 只用于日历和日期判据），
所以回放要由驱动在每个日期只写出「当天及以前」的行。值班脚本的过滤逻辑不改。

用法：k10_replay.py <场景目录>
场景目录里放：
  k10.json          原样拷进临时项目的 .workflow/
  leaderboard.tsv   原样拷进去（整场不变）
  rows.tsv          表头至少 date pkg score，可带 local、final。final 列（终评分）值班脚本看不到，
                    驱动只把它和触发一起打印，用来对照「可见涨、终评不涨」这类场景。
输出：每个日期一行「D rc=N 触发 kind:id,... 可见最好 X 终评最好 Y」，最后一行「回放 N 天，K9 判定失败 M 天」。
退出码：0 正常；1 有某天 K9 判定失败（值班 rc=2）；2 用法或场景文件错。
第三者用桩代替，不调模型。
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

WATCH = Path(__file__).resolve().parent.parent / "k10-watch.py"
STUB = """#!/bin/sh
case "$*" in *SendMessage*) echo SENT ;; *) cat >/dev/null; echo 'S1 回放桩' ;; esac
"""
VISIBLE_COLS = ("date", "pkg", "score", "local")


def num(s):
    try:
        float(s)
        return True
    except ValueError:
        return False


def main():
    if len(sys.argv) != 2:
        print("用法：k10_replay.py <场景目录>", file=sys.stderr)
        return 2
    src = Path(sys.argv[1])
    try:
        lines = [l for l in (src / "rows.tsv").read_text(encoding="utf-8").splitlines() if l.strip()]
        json.loads((src / "k10.json").read_text(encoding="utf-8"))
        (src / "leaderboard.tsv").stat()
    except (OSError, ValueError) as e:
        print(f"场景文件错：{e}", file=sys.stderr)
        return 2
    head = lines[0].split("\t") if lines else []
    if not {"date", "pkg", "score"} <= set(head):
        print("场景文件错：rows.tsv 表头至少要有 date pkg score", file=sys.stderr)
        return 2
    rows = [dict(zip(head, l.split("\t"))) for l in lines[1:]]
    cols = [c for c in VISIBLE_COLS if c in head]
    tmp = Path(tempfile.mkdtemp(prefix="k10-replay-"))
    try:
        proj = tmp / "proj"
        wf = proj / ".workflow"
        (wf / "templates").mkdir(parents=True)
        (proj / "context.md").write_text("# ctx\nworkflow-mode: competition\n", encoding="utf-8")
        cfg = json.loads((src / "k10.json").read_text(encoding="utf-8"))
        for rc in cfg.get("roles", {}).values():
            t = proj / rc["template"]
            t.parent.mkdir(parents=True, exist_ok=True)
            t.write_text("回放模板\n", encoding="utf-8")
        shutil.copy(src / "k10.json", wf / "k10.json")
        shutil.copy(src / "leaderboard.tsv", wf / "leaderboard.tsv")
        stub = tmp / "claude"
        stub.write_text(STUB, encoding="utf-8")
        stub.chmod(0o755)
        env = dict(os.environ, K10_CLAUDE=str(stub))
        days = sorted({r["date"] for r in rows})
        failed = 0
        for d in days:
            upto = [r for r in rows if r["date"] <= d]
            (wf / "scores.tsv").write_text(
                "\n".join(["\t".join(cols)] + ["\t".join(r.get(c, "") for c in cols) for r in upto]) + "\n",
                encoding="utf-8")
            before = set((wf / "reports").glob("*.md")) if (wf / "reports").exists() else set()
            p = subprocess.run([sys.executable, str(WATCH), str(proj)], capture_output=True, text=True,
                               env=dict(env, K10_TODAY=d))
            new = sorted(set((wf / "reports").glob("*.md")) - before) if (wf / "reports").exists() else []
            fired = sorted({m.group(1) for f in new
                            for m in [re.search(r"trigger=(\S+) ", f.read_text(encoding="utf-8"))] if m})
            if p.returncode == 2:
                failed += 1
            vis = max((float(r["score"]) for r in upto if num(r["score"])), default=None)
            fin = [float(r["final"]) for r in upto if num(r.get("final", ""))]
            print(f"{d} rc={p.returncode} 触发 {','.join(fired) or '无'} 可见最好 {'—' if vis is None else f'{vis:g}'}"
                  + (f" 终评最好 {max(fin):g}" if fin else ""))
            if p.returncode == 2:
                print("  " + p.stdout.strip().splitlines()[-1] if p.stdout.strip() else "  " + p.stderr.strip()[-300:])
        print(f"回放 {len(days)} 天，K9 判定失败 {failed} 天")
        return 1 if failed else 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
