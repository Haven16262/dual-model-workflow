#!/usr/bin/env python3
"""handoff-check — 工作者交接块的机械核对（WORKFLOW.md「工作者写入「本 Phase 历史」」「切换触发条件」里能由脚本判的部分）。

用法: handoff-check.py [context.md 路径，默认 ./context.md] [--no-git] [--fresh 分钟] [--now "YYYY-MM-DD HH:MM"]
  在项目根目录跑。工作者写完交接块、说切换话术之前跑一次；全局者接手时（/as-overseer 第 4 步）再跑一次。
  --no-git   不查提交与工作树（只查 context.md 里的文字）；测试和只读审计用
  --fresh N  另查：交接块时间戳距现在不超过 N 分钟（工作者交接时用 120；全局者复查时不带）
  --now      测试用，替代当前时间（本机时区）

查的是「最后一条工作者条目」（标题含「工作者」的最后一个 `## [时间]` / `### [时间]`），逐项。条目边界与标题识别不看代码围栏里的行
（闸门输出里 `git status -sb` 的第一行就是 `## main...origin/main`，不能当成下一个条目）；git 命令在 context.md 所在目录跑（不是当前目录）：
  H0  最后一条工作者条目之后不能再有别的条目：已有全局者条目，说明这一轮没有新的工作者交接块（新块没写，或标题格式写错——漏中括号、
      `####`、没写「工作者」——于是脚本落回上一轮已通过的旧块）；之后出现标题像时间戳条目、却认不出是工作者条目的，同样报
  H1  标题时间戳能解析；不晚于现在 +15 分钟；不早于上一条条目（两条都带同一时区后缀或都不带时才比）；--fresh 时距现在不超过 N 分钟。
      标题里的时区后缀（UTC、UTC+8、+08:00、Z）先换算成本机时间再和「现在」比；认不出的后缀（如 CST，有歧义）不和现在比，在末行「跳过」里写明
  H2  完成阶段块（含「完成情况」，仅此类块查）：开头有「提交：`<sha>`」或「提交：无（原因）」；有 sha 时 git 认它是 commit 且是 HEAD 的祖先
  H3  完成阶段块：「闸门结果」「spec 修正」「关键决策点」三个标签都在；「关键决策点」之后四个关键词（架构/接口变动、安全相关、偏离原计划、未解决的疑虑）都出现
  H4  「闸门结果」不是「无」时，其中至少有一处 rc=<数字>（逐条是否都有 rc，机械判不了，只查「一处都没有」）
  H5  非完成阶段块（没有「完成情况」）：「问题」「已尝试」「需要决策」三个标签都在
  H6  「## 当前状态」里有「未验证的前提」「backlog」「最终评判」三行（行首标签；去掉 HTML 注释后判；省略和写「无」是两回事）。
      「最终评判」缺行只提示（模板 context.md 预置「_待开工确认_」，开工确认时全局者改写；规则见 .workflow/outcome.md）；
      这一行是骨架；缺行时只印一行「ℹ」提示、不计入退出码，是过渡期有意的安排（存量项目升级后没有这一行，工作者又无权补写）。
      这一行在时，另对取值印三条「ℹ」提示，同样不计入退出码（这一行由全局者写，工作者改不了）：
        ① 还是预置值「_待开工确认_」（印了这条就不再查②③）；
        ② 取值开头与模式行不符：模式行照启动器的读法取（全文行首 `workflow-mode:`，恰好一行、值认得才查，否则在末行「跳过」里写明），
           project → 「见 `docs/outcome-chain.md`」或「无外部评判」，competition → 「见 `docs/external-baseline.md`」，
           research → 「见 `docs/research-claim.md`」（「见」与反引号之间有无空白都认，反引号必填）；
        ③ 取值里第一对反引号包住的 .md 路径（相对 context.md 所在目录）不存在。
      同口径另查一处：「## 跨 Phase 关键约定」里 `契约路径：` 行（行首标签，去掉围栏与 HTML 注释后判）还含模板预置的
      「待开工确认」时印「ℹ」提示（security-scan 把它当「无」、不查契约面）；没有这一节或这一行时不提示。
  H7  完成阶段块才查：工作树除 context*.md、sessions.md 外没有未提交改动（完成阶段交接前必须先提交）。非完成阶段块（触发切换时）
      常有未提交的半成品，不查 H7
  H8  交接块里没有以 workflow-mode: 开头的行（含缩进、workflow_mode、全角冒号、大小写变体）：整个 context.md 只许「当前状态」里有那一行，
      别处写成「模式：competition」，否则启动器（dual-model-mode.sh）会拒绝启动
  H9  完成阶段块才查：「当前状态」里有「闸门清单」这一行时，清单里每条未撤的命令（每条列表项第一对反引号里的内容；
      项首（列表符之后）是「❌」的跳过，正文里出现「已撤」不跳；第一对反引号是 .md 路径的项不算命令；
      没有反引号命令的项只提示、不计入退出码）都要在「闸门结果」里出现：作为完整的一段反引号内容，
      或作为一行命令的开头（其后是行尾、; | & < > 这类 shell 记号、—、#，或全角空格加说明；`pytest tests/a.py` 不覆盖 `pytest`）；
      同一行（去掉反引号片段后）有「未跑 / 没跑 / 未执行 / not run」这类说法的不算，不分前后（命令本身含 not run 不影响）；
      代价是「`a` rc=0；`b` 未跑」会把 a 也判成未覆盖（误报，全局者看得见）。
      「闸门结果」截断在下一个交接块标签（`**x：**`、`- **x：**`、`2. **x：**`）处，围栏里的行不算。清单逐项读到下一个常驻标签行为止
      （已知常驻标签后紧跟冒号，见 RESIDENT_LABELS；以粗体开头的清单项不算结束）。
      溢出指针：「闸门清单：」后是「见 `x.md`」（后面可带说明），或这一行只有一个 .md 路径且文件存在；读那个文件里带反引号的列表项
      （没有反引号的列表行当说明忽略）。既不是指针、也读不到任何清单项的，只提示、不计入退出码。
      「当前状态」和溢出文件都先屏蔽代码围栏和 HTML 注释。没有这一行时跳过（闸门清单是默认值，项目没启用）
不查（机械判不了，写在这里免得被当成查过）：交接块内容是否属实、闸门原始输出是否真是命令输出、「当前状态」轮换部分有没有被工作者覆盖、
  每个闸门是否逐条带 rc、关键决策点各项是否「无」得合理；H9 里命令是否真跑过、「未跑」的其他说法（如「这轮先不管 `pytest`」）
  —— 只认上面列的几个词，换个说法会被当成覆盖。
  构造出来的对抗写法也不追：HTML 注释里包着代码围栏（围栏先屏蔽，注释的闭合可能被吞）、围栏里的 `# 命令`（# 当提示符去掉后算覆盖）、
  四个反引号的外围栏套三个反引号的示例（按三个字符开合）。
原则：解析不了就报出来（发现或「ℹ」提示），不静默当作没有。
退出码：0 查的项都通过；3 有发现（逐条列出）；1 范围算不出（找不到 context.md、没有工作者条目、没有「## 当前状态」）；2 用法错误。
每次末尾印「查了 … 项」一行，说明查了哪些、哪些因 --no-git 等跳过。不输出「没有新东西」。
"""
import datetime
import re
import subprocess
import sys
from pathlib import Path

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8")
    except (AttributeError, ValueError):
        pass

HDR = re.compile(r"^#{2,3} \[(\d{4}-\d\d-\d\d) (\d\d:\d\d)([^\]]*)\](.*)$")
ROLE = re.compile(r"工作者|全局者")
SHA = re.compile(r"提交[：:]\s*`?([0-9a-f]{7,40})`?")
NO_COMMIT = re.compile(r"提交[：:]\s*无[（(]")
KEYS = ["架构/接口变动", "安全相关", "偏离原计划", "未解决的疑虑"]


def label(name):
    return re.compile(r"\*\*\s*" + re.escape(name))


def entry_re(name):
    # 「当前状态」里的行首标签：`**名字:**`、`**名字(括号):**`，或列表项 `- 名字:`；冒号半角全角都行（H6、H9 共用）
    return re.compile(r"^[ \t]*(?:[-*+][ \t]+)?(?:\*\*[ \t]*)?" + re.escape(name) + r"(?:[（(][^）)\n]*[）)])?\**[ \t]*[:：]", re.M)


def parse_ts(date, hm):
    return datetime.datetime.strptime(f"{date} {hm}", "%Y-%m-%d %H:%M")


GITDIR = "."


def git(*args):
    # -C <context.md 所在目录>：传了别处的 context.md 时，H2/H7 查的是那个仓库，不是当前目录的仓库
    # 输出一律按 UTF-8 解码（Windows 的默认编码是 cp936，git status 里带中文的路径会抛错或乱码）
    r = subprocess.run(["git", "-C", GITDIR, "--no-optional-locks", *args], capture_output=True)
    r.stdout, r.stderr = r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")
    return r


def fence_mask(lines):
    """每行是否在代码围栏里（含围栏行本身）。``` 或 ~~~ 开头的行切换；围栏没闭合则到文末都算围栏里。"""
    mask, fence = [], None
    for l in lines:
        t = l.lstrip()
        if fence is None and (t.startswith("```") or t.startswith("~~~")):
            fence = t[:3]
            mask.append(True)
        elif fence is not None:
            mask.append(True)
            if t.startswith(fence):
                fence = None
        else:
            mask.append(False)
    return mask


def strip_comments(text):
    """去掉 HTML 注释（非贪婪；没闭合的 <!-- 到文末都算注释）。"""
    return re.sub(r"<!--.*?(?:-->|\Z)", "", text, flags=re.S)


def masked(text):
    """围栏里的行换成空行，再去 HTML 注释：「当前状态」和闸门清单溢出文件都这样读。"""
    ls = text.split("\n")
    m = fence_mask(ls)
    return strip_comments("\n".join("" if m[i] else l for i, l in enumerate(ls)))


# 「当前状态」里常驻部分的标签行：已知常驻标签（WORKFLOW.md「当前状态」格式块）后紧跟冒号，粗体或列表写法都认。
# 闸门清单逐项读到这里为止；清单项以粗体开头（`- **单测：** `pytest``）、标签只是前缀（`- 工作模式检查：…`）都不算结束
RESIDENT_LABELS = ("阶段", "当前任务", "关键依据文档", "任务清单", "未验证的前提", "backlog", "最终评判", "闸门清单", "工作模式")
RESIDENT = re.compile(r"^[ \t]*(?:[-*+][ \t]+)?(?:\*\*[ \t]*)?(?:" + "|".join(map(re.escape, RESIDENT_LABELS))
                      + r")(?:[（(][^）)\n]*[）)])?\**[ \t]*[:：]")
# 已撤的清单项：项首（列表符之后，可带粗体）是 ❌；正文里出现「已撤」两个字不算
RETIRED = re.compile(r"^\s*[-*+]\s+(?:\*\*\s*)?❌")
# 闸门清单里指向文档的项（第一对反引号是一个 .md 路径，如「- 规则见 `.workflow/outcome.md`」）不是闸门命令
DOC_REF = re.compile(r"[^\s`]+\.md")
# 「未跑」类说法：同一行里出现时，这一行里的命令不算覆盖（只认这几种写法，见文首「不查」）
NOT_RUN = re.compile(r"未跑|没跑|没有跑|不跑|未执行|没执行|没有执行|not run", re.I)   # 不收「跳过 / skipped」：测试输出的计数行里常有


def covered(cmd, gate_text):
    """命令原文作为完整的一段反引号内容出现，或作为一行命令的开头出现（其后是行尾、; | & < > 这类 shell 记号、
    —、#，或全角空格加说明），算覆盖。反引号写法：去掉该行所有反引号片段后，剩下的文字里有「未跑」类说法的不算，不分前后
    （命令本身含 not run 不影响；代价：「`a` rc=0；`b` 未跑」会把 a 也判成未覆盖——误报，全局者看得见）。
    整行命令写法：命令之后有「未跑」类说法的不算。
    只归一半角空白（全角空格保留，用来区分「命令　说明」和「命令 参数」）。"""
    norm = lambda t: re.sub(r"[ \t]+", " ", t).strip()
    c = norm(cmd)
    for l in gate_text.split("\n"):
        not_run = bool(NOT_RUN.search(re.sub(r"`[^`]*`", "", l)))
        for m in re.finditer(r"`([^`\n]+)`", l):
            if norm(m.group(1)) == c and not not_run:
                return True
        body = re.sub(r"^\s*(?:[-*+]\s+)?(?:[$>#]\s+)?", "", norm(l))
        if (body == c or re.match(re.escape(c) + r"(?:[ \t]*(?:[;|&<>—#]|\d+>)|\u3000)", body)) and not NOT_RUN.search(body[len(c):]):
            return True
    return False


def tz_offset(tz):
    """标题时区后缀 -> timedelta（相对 UTC）；没写后缀 -> None（按本机时间）；认不出 -> ValueError。"""
    t = tz.strip()
    if not t:
        return None
    if re.fullmatch(r"(UTC|GMT|Z)", t, re.I):
        return datetime.timedelta(0)
    m = re.fullmatch(r"(?:UTC|GMT)?\s*([+-])(\d{1,2})(?::?(\d\d))?", t, re.I)
    if not m:
        raise ValueError(t)
    d = datetime.timedelta(hours=int(m.group(2)), minutes=int(m.group(3) or 0))
    return d if m.group(1) == "+" else -d


# H6「最终评判」取值开头按模式映射（outcome.md「最终评判」一行；比赛、研究模式的写法见 competition.md、research.md）
FINAL_PREFIX = {
    "project": ("见 `docs/outcome-chain.md`", "无外部评判"),
    "competition": ("见 `docs/external-baseline.md`",),
    "research": ("见 `docs/research-claim.md`",),
}


def final_hints(val, text, root, skipped):
    """「最终评判」一行在时，对取值给 ①②③ 三条提示（只提示，不计入退出码）；②没查成时记进 skipped。"""
    if "待开工确认" in val:
        return ["H6 「最终评判」还是模板预置值「_待开工确认_」（只提示，不计入退出码）：开工确认时由全局者改写，规则见 .workflow/outcome.md"]
    hints = []
    modes = [l.rstrip("\r") for l in text.split("\n") if l.startswith("workflow-mode:")]
    mode = modes[0][len("workflow-mode:"):].strip() if len(modes) == 1 else None
    if mode not in FINAL_PREFIX:
        skipped.append(f"H6「最终评判」开头与模式对照（模式行{'有 ' + str(len(modes)) + ' 行' if len(modes) > 1 else '没有' if not modes else '的值不认得'}）")
    elif not re.sub(r"^见\s*`", "见 `", val).startswith(FINAL_PREFIX[mode]):   # 「见」与反引号之间空白可有可无（同 H9 的 见\s*），反引号必填
        want = "」或「".join(FINAL_PREFIX[mode])
        hints.append(f"H6 「最终评判」的取值开头和模式 {mode} 对不上（只提示，不计入退出码）：应以「{want}」开头，现为「{val[:40]}」；由全局者核对")
    m = re.search(r"`([^`\s]+\.md)`", val)
    if m and not (root / m.group(1)).is_file():
        hints.append(f"H6 「最终评判」指向的 {m.group(1)} 不存在（只提示，不计入退出码）：由全局者补交或改指针")
    return hints


def main(argv):
    path, no_git, fresh, now = "context.md", False, None, None
    i = 1
    pos = []
    while i < len(argv):
        a = argv[i]
        if a == "--no-git":
            no_git = True
        elif a == "--fresh" and i + 1 < len(argv):
            try:
                fresh = int(argv[i + 1])
            except ValueError:
                print(__doc__, file=sys.stderr)
                return 2
            i += 1
        elif a == "--now" and i + 1 < len(argv):
            try:
                now = datetime.datetime.strptime(argv[i + 1], "%Y-%m-%d %H:%M")
            except ValueError:
                print(__doc__, file=sys.stderr)
                return 2
            i += 1
        elif a.startswith("--"):
            print(__doc__, file=sys.stderr)
            return 2
        else:
            pos.append(a)
        i += 1
    if len(pos) > 1:
        print(__doc__, file=sys.stderr)
        return 2
    if pos:
        path = pos[0]
    global GITDIR
    p = Path(path)
    if not p.is_file():
        print(f"handoff-check：找不到 {path}，范围算不出", file=sys.stderr)
        return 1
    GITDIR = str(p.resolve().parent)
    lines = p.read_text(encoding="utf-8", errors="replace").split("\n")
    infence = fence_mask(lines)
    now = now or datetime.datetime.now().replace(second=0, microsecond=0)

    # 当前状态区段
    cs = [i for i, l in enumerate(lines) if not infence[i] and re.match(r"^## 当前状态", l)]
    if not cs:
        print("handoff-check：没有「## 当前状态」，范围算不出", file=sys.stderr)
        return 1
    cs_end = next((j for j in range(cs[0] + 1, len(lines)) if not infence[j] and lines[j].startswith("## ")), len(lines))
    # 屏蔽围栏（整行换成空行，行数不变）；HTML 注释在 H6 前去掉（strip_comments）
    cur_state = "\n".join("" if infence[j] else lines[j] for j in range(cs[0], cs_end))

    # 条目
    heads = []
    for i, l in enumerate(lines):
        m = HDR.match(l) if not infence[i] else None
        if m:
            r = ROLE.search(m.group(4))
            heads.append((i, m, r.group(0) if r else None))
    worker = [h for h in heads if h[2] == "工作者"]
    if not worker:
        print("handoff-check：context.md 里没有工作者条目（没有标题含「工作者」的 `## [时间]` 行），范围算不出", file=sys.stderr)
        return 1
    hi, hm, _ = worker[-1]
    nxt = next((j for j in range(hi + 1, len(lines)) if not infence[j] and (lines[j].startswith("## ") or HDR.match(lines[j]))), len(lines))
    block = "\n".join(lines[hi:nxt])
    findings, checked, skipped, notes = [], [], [], []

    # H0
    checked.append("H0 最后一条工作者条目之后没有别的条目")
    fmt = "标题要写成 `## [YYYY-MM-DD HH:MM] 工作者 …`（中括号、两个或三个 #、含「工作者」）"
    later = [h for h in heads if h[0] > hi]
    ov = [h for h in later if h[2] == "全局者"]
    if ov:
        findings.append(f"H0 最后一条工作者条目（第 {hi + 1} 行，{hm.group(1)} {hm.group(2)}）之后已有全局者条目（第 {ov[0][0] + 1} 行）：这一轮没有新的工作者交接块，"
                        f"下面查的是上一轮的旧块。新块没写，或标题格式错了 —— {fmt}")
    norole = [h for h in later if h[2] is None]
    odd = [j for j in range(hi + 1, len(lines)) if not infence[j] and re.match(r"^#{1,6}\s*\[?\d{4}-\d\d-\d\d[ T]\d\d:\d\d", lines[j]) and not HDR.match(lines[j])]
    bad_titles = sorted([h[0] for h in norole] + odd)
    if bad_titles:
        findings.append(f"H0 最后一条工作者条目之后第 {bad_titles[0] + 1} 行有个像交接块的标题，但认不出是工作者条目：{lines[bad_titles[0]][:50]!r} —— {fmt}；"
                        "写错的话，下面查的是上一轮的旧块")

    # H1
    checked.append("H1 时间戳")
    try:
        ts = parse_ts(hm.group(1), hm.group(2))
        tz = hm.group(3).strip()
        ts_local = ts          # 与「现在」比的那个值（本机时间）
        vs_now = True
        try:
            off = tz_offset(tz)
            if off is not None:
                ts_local = ts - off + datetime.datetime.now().astimezone().utcoffset()
        except ValueError:
            vs_now = False
            skipped.append(f"H1 与现在比较（标题时区后缀「{tz}」认不出，不换算）")
        if vs_now and ts_local > now + datetime.timedelta(minutes=15):
            findings.append(f"H1 交接块时间 {ts:%Y-%m-%d %H:%M}{(' ' + tz) if tz else ''} 晚于现在（{now:%Y-%m-%d %H:%M}）超过 15 分钟：时间戳要先跑 date 取，不凭感觉")
        prev = [h for h in heads if h[0] < hi]
        if prev:
            pm = prev[-1][1]
            if pm.group(3).strip() == tz:
                pts = parse_ts(pm.group(1), pm.group(2))
                if ts < pts:
                    findings.append(f"H1 交接块时间 {ts:%Y-%m-%d %H:%M} 早于上一条条目 {pts:%Y-%m-%d %H:%M}")
        if vs_now and fresh is not None and now - ts_local > datetime.timedelta(minutes=fresh):
            findings.append(f"H1 交接块时间 {ts:%Y-%m-%d %H:%M}{(' ' + tz) if tz else ''} 距现在超过 {fresh} 分钟（--fresh）：这不是刚写的块，或时间戳不是跑 date 取的")
    except ValueError:
        findings.append(f"H1 标题里的时间戳解析不了：{lines[hi][:60]}")

    complete = bool(label("完成情况").search(block))
    gate_text = None
    if complete:
        # H2
        m = SHA.search(block)
        if m:
            sha = m.group(1)
            if no_git:
                skipped.append("H2 提交 sha 与祖先关系（--no-git）")
                checked.append("H2 提交行（只查格式）")
            else:
                checked.append("H2 提交行 + git 核对")
                t = git("cat-file", "-t", sha)
                if t.returncode != 0 or t.stdout.strip() != "commit":
                    findings.append(f"H2 提交 `{sha}` 不是这个仓库里的 commit（git cat-file -t 的结果：{t.stdout.strip() or t.stderr.strip()[:60]}）")
                elif git("merge-base", "--is-ancestor", sha, "HEAD").returncode != 0:
                    findings.append(f"H2 提交 `{sha}` 不是 HEAD 的祖先：下一轮安全预检会把它略过")
        elif NO_COMMIT.search(block):
            checked.append("H2 提交行（「提交：无（原因）」）")
        else:
            checked.append("H2 提交行")
            findings.append("H2 「完成情况」里没有「提交：`<sha>`」，也没有「提交：无（原因）」：先提交再交接")
        # H3
        checked.append("H3 完成阶段三个标签 + 四个关键词")
        for name in ("闸门结果", "spec 修正", "关键决策点"):
            if not label(name).search(block):
                findings.append(f"H3 完成阶段块缺「{name}」")
        k = label("关键决策点").search(block)
        if k:
            tail = block[k.start():]
            missing = [w for w in KEYS if w not in tail]
            if missing:
                findings.append("H3 「关键决策点」之后缺：" + "、".join(missing) + "（每项必须显式回答，无则写「无」）")
        # H4
        checked.append("H4 闸门结果里有 rc=")
        g = label("闸门结果").search(block)
        if g:
            # 只在已知的下一个标签处截断（不在任意粗体短语处截断：闸门输出和说明里常有粗体）；
            # 标签可以写成 `**x：**`、`- **x：**`、`2. **x：**`；围栏里的行不算（闸门输出里可能正好有这几个词）
            gls = block[g.end():].split("\n")
            gfm = fence_mask(gls)
            cut = next((i for i in range(1, len(gls)) if not gfm[i]
                        and re.match(r"[ \t]*(?:[-*+][ \t]+|\d+[.)][ \t]+)?\*\*\s*(spec 修正|关键决策点|附带变动|完成情况)", gls[i])), len(gls))
            gt = "\n".join(gls[:cut])
            gate_text = gt
            first = gt.lstrip("：: *\n").split("\n", 1)[0].strip()
            if not re.match(r"无([（(。]|$)", first) and not re.search(r"rc\s*=\s*\d+", gt):   # 「无」「无。」「无（原因）」都算没有闸门
                findings.append("H4 「闸门结果」不是「无」，却一处 rc=<数字> 都没有：每条闸门要写退出码，不从输出推断")
    else:
        checked.append("H5 非完成阶段块的三个标签")
        for name in ("问题", "已尝试", "需要决策"):
            if not label(name).search(block):
                findings.append(f"H5 交接块（没有「完成情况」，按触发条件格式）缺「{name}」")

    # H6
    checked.append("H6 当前状态里的「未验证的前提」「backlog」「最终评判」")
    # 去掉 HTML 注释（可能跨行）后，只认行首标签：`**名字:**`、`**名字(括号):**`，或列表项 `- 名字:`；冒号半角全角都行。
    # 不能用子串：模板注释里本来就写着这两个词，正文里顺口提到也会误过
    state_body = strip_comments(cur_state)
    for name in ("未验证的前提", "backlog", "最终评判"):
        if not entry_re(name).search(state_body):
            if name == "最终评判":
                # 骨架；缺行只提示、不计入退出码是过渡期有意安排（存量项目升级后没有这一行，工作者又无权补写），与 outcome.md 一致
                notes.append("H6 「## 当前状态」里没有「最终评判」这一行（只提示，不计入退出码）：工作者照常交接，在『未解决的疑虑』里写明，由全局者补"
                             "（模板预置「**最终评判：** _待开工确认_」，规则见 .workflow/outcome.md）")
            else:
                findings.append(f"H6 「## 当前状态」里没有「{name}」这一行（没有就写「无」，省略不行）")
    fm = entry_re("最终评判").search(state_body)
    if fm:
        val = state_body[fm.end():].split("\n", 1)[0].strip().lstrip("*").strip(" \t\r\u3000")
        notes.extend(final_hints(val, "\n".join(lines), p.resolve().parent, skipped))
    # 同口径：「跨 Phase 关键约定」的「契约路径：」还是模板预置值（只提示，不计入退出码）
    kp = [i for i, l in enumerate(lines) if not infence[i] and re.match(r"^## 跨 Phase 关键约定", l)]
    if kp:
        kp_end = next((j for j in range(kp[0] + 1, len(lines)) if not infence[j] and lines[j].startswith("## ")), len(lines))
        kp_body = strip_comments("\n".join("" if infence[j] else lines[j] for j in range(kp[0], kp_end)))
        cm = entry_re("契约路径").search(kp_body)
        if cm and "待开工确认" in kp_body[cm.end():].split("\n", 1)[0]:
            notes.append("H6 「跨 Phase 关键约定」的「契约路径：」还是模板预置值（含「待开工确认」，只提示，不计入退出码）："
                         "预检按「无」处理、不查契约面；开工确认时由全局者改写，规则见 .workflow/outcome.md「契约路径」")

    # H9：闸门清单覆盖（只对完成阶段块；清单不存在时跳过）
    gl = entry_re("闸门清单").search(state_body)
    if not complete:
        skipped.append("H9 闸门清单覆盖（非完成阶段块不查）")
    elif not gl:
        skipped.append("H9 闸门清单覆盖（「当前状态」里没有「闸门清单」这一行，默认值未启用）")
    else:
        checked.append("H9 闸门清单覆盖")
        head_rest = state_body[gl.end():].split("\n", 1)[0].strip(" \t*")
        # 溢出指针：「见 `x.md`」开头（后面可以带说明，如「（共 5 条）」），或这一行只有一个 .md 路径且那个文件存在。
        # 同行单条命令（`markdownlint README.md`）不当指针
        ptr = re.match(r"见\s*`([^`\s]+\.md)`", head_rest)
        if not ptr:
            bare = re.fullmatch(r"`([^`\s]+\.md)`[\s。]*", head_rest)
            ptr = bare if bare and (Path(GITDIR) / bare.group(1)).is_file() else None
        items = None
        overflow = False
        if ptr:
            gp = Path(GITDIR) / ptr.group(1)
            if gp.is_file():
                overflow = True
                # 溢出文件允许写说明：只读带反引号的列表项，没有反引号的列表行忽略
                items = [l for l in masked(gp.read_text(encoding="utf-8", errors="replace")).split("\n") if re.match(r"^\s*[-*+]\s", l) and "`" in l]
            else:
                findings.append(f"H9 「闸门清单」指向 `{ptr.group(1)}`，这个文件不存在（相对 context.md 所在目录）")
        else:
            items = []
            for l in state_body[gl.end():].split("\n")[1:]:
                # 逐项读到下一个常驻标签行、标题或非列表正文为止
                if RESIDENT.match(l) or re.match(r"^\s*#", l) or (l.strip() and not re.match(r"^\s*[-*+]\s", l)):
                    break
                if l.strip():
                    items.append(l)
        if items is not None:
            cmds, nocmd = [], []
            for l in items:
                if RETIRED.match(l):
                    continue
                m = re.search(r"`([^`]+)`", l)
                if m and DOC_REF.fullmatch(m.group(1)):
                    continue
                if m:
                    cmds.append(m.group(1))
                else:
                    nocmd.append(l.strip())
            # 下面两类是全局者写的清单格式问题，工作者改不了：只提示、不计入退出码（同 H6「最终评判」）。解析不了就报出来，不静默当作没有
            if nocmd:
                notes.append("H9 「闸门清单」里有项没有反引号包住的命令，核对不了（只提示，不计入退出码）：" + "；".join(x[:40] for x in nocmd[:3]) + ("…" if len(nocmd) > 3 else "")
                             + "（每项写成 `- `<命令>`（可重跑）—— 立于 Phase N`；由全局者补）")
            if not cmds and not nocmd and not re.match(r"`?无`?([\s（(。，,；;—-]|$)", head_rest) and not (overflow and items):
                notes.append("H9 「闸门清单」这一行既不是溢出指针（「见 `docs/gates.md`」），" + ("指向的文件里" if overflow else "下面") + "也读不到任何清单项（只提示，不计入退出码）："
                             + f"{head_rest[:40]!r}；没有闸门就写「无」，由全局者改")
            gtext = gate_text if gate_text is not None else ""
            missing = [c for c in cmds if not covered(c, gtext)]
            if missing:
                findings.append("H9 「闸门结果」没覆盖「闸门清单」里未撤的命令：" + "、".join(f"`{c}`" for c in missing[:5]) + ("…" if len(missing) > 5 else "")
                                + "（每轮跑清单里的全部；要撤一条，由全局者在清单里标「❌ 已撤」并写理由）")

    # H7：只对完成阶段块查。触发切换（非完成阶段）时工作者常有未提交的半成品，查了只会误报
    if not complete:
        skipped.append("H7 工作树（非完成阶段块不查：切换时常有未提交的半成品）")
    elif no_git:
        skipped.append("H7 工作树未提交改动（--no-git）")
    else:
        st = git("status", "--porcelain")
        if st.returncode != 0:
            findings.append(f"H7 git status 失败：{st.stderr.strip()[:80]}")
            checked.append("H7 工作树")
        else:
            checked.append("H7 工作树")
            dirty = [l for l in st.stdout.splitlines() if l.strip()]
            dirty = [l for l in dirty if not re.search(r"(^|/)(context[^/]*\.md|sessions\.md)$", l[3:].strip().strip('"'))]
            if dirty:
                findings.append(f"H7 有 {len(dirty)} 个文件未提交（不含 context*.md、sessions.md）：" + "；".join(l.strip() for l in dirty[:5]) + ("…" if len(dirty) > 5 else ""))

    # H8
    checked.append("H8 交接块里没有 workflow-mode 行")
    for off, l in enumerate(block.split("\n")):
        if re.match(r"^\s*workflow[-_]mode\s*[:：]", l, re.I):
            findings.append(f"H8 交接块第 {off + 1} 行以 workflow-mode: 开头：整个 context.md 只许「当前状态」里有这一行，别处写成「模式：competition」，否则启动器会拒绝启动")
            break

    for f in findings:
        print(f"  ⚠ {f}")
    for f in notes:
        print(f"  ℹ {f}")
    print(f"handoff-check：{path} 最后一条工作者条目在第 {hi + 1} 行（{hm.group(1)} {hm.group(2)}，{'完成阶段' if complete else '非完成阶段'}格式）；"
          f"查了 {len(checked)} 项（{'、'.join(checked)}）"
          + (f"；跳过 {len(skipped)} 项（{'、'.join(skipped)}）" if skipped else "") + f"；发现 {len(findings)} 项" + (f"；提示 {len(notes)} 项（不计入退出码）" if notes else ""))
    return 3 if findings else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
