#!/usr/bin/env bash
# Regression test for scripts/handoff-check.py. Usage: bash test_handoff_check.sh
# 每条规则 H1–H7 至少一个「报」和一个「不报」的用例；范围算不出（退出 1）、用法错误（退出 2）也各有一例。
# Output: "checked N cases: all passed" or failures; exit 1 on any failure.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); PY="${HANDOFF_PY:-$HERE/../handoff-check.py}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
n=0; fail=0
NOW="2026-11-18 12:00"
chk() { # name rc_want regex(or '-' = 不匹配任何) -- args...
  local name=$1 want=$2 re=$3; shift 4
  n=$((n+1)); out=$(cd "$PROJ" && python3 "$PY" "$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && { [ "$re" = - ] || printf '%s' "$out" | grep -qE -- "$re"; }; then :; else
    fail=$((fail+1)); echo "FAIL $name: rc=$rc want=$want re=$re"; printf '%s\n' "$out" | tail -4 | sed 's/^/    /'; fi
}
nochk() { # name regex -- args...  : 输出里不许出现 regex（rc 不限）
  local name=$1 re=$2; shift 3
  n=$((n+1)); out=$(cd "$PROJ" && python3 "$PY" "$@" 2>&1)
  if printf '%s' "$out" | grep -qE -- "$re"; then fail=$((fail+1)); echo "FAIL $name: 不该出现 $re"; printf '%s\n' "$out" | tail -4 | sed 's/^/    /'; fi
}
FINAL='**最终评判：** 无外部评判：使用者 = 用户本人，当场用\n'
state() { printf "## 当前状态\n**阶段:** P\n**未验证的前提:** 无\n**backlog(未决项):** 无\n$FINAL\n"; }
mkproj() { # 建一个带提交的 git 项目，$PROJ 指向它；HEAD sha 放 $SHA
  PROJ=$(mktemp -d -p "$T"); (cd "$PROJ" && git init -q . && echo a > f.txt && git add f.txt && git commit -qm init) ; SHA=$(cd "$PROJ" && git rev-parse --short HEAD)
}
full_block() { # $1=sha  $2=时间  → 完成阶段块
  cat <<EOB
## [$2] 工作者 — 做完了
**完成情况：** 提交：\`$1\`；做了 X
**任务进度：**
- [x] 任务 1
**闸门结果：**
- 单测（可重跑）：\`bash t.sh\` —— rc=0；本轮通过；上一轮首次
**spec 修正：** 无
**关键决策点：**
- 架构/接口变动：无
- 安全相关：无
- 偏离原计划：无
- 未解决的疑虑：无
EOB
}

# ---- H 全过 ----
mkproj; { echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk pass-all 0 '发现 0 项' -- --now "$NOW"
chk pass-all-prints-scope 0 '查了 [0-9]+ 项（H0 .*H1 时间戳、H2 提交行 \+ git 核对.*H7 工作树' -- --now "$NOW"
nochk no-nothing-new-sentence '没有新东西|无新发现' -- --now "$NOW"
chk pass-fresh 0 '发现 0 项' -- --now "$NOW" --fresh 120

# ---- H1 ----
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 13:00"; } > "$PROJ/context.md"
chk h1-future 3 'H1 交接块时间.*晚于现在' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:50"; } > "$PROJ/context.md"
nochk h1-within-skew-ok "⚠ H1" -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 08:00"; } > "$PROJ/context.md"
chk h1-fresh-old 3 'H1 .*超过 120 分钟' -- --now "$NOW" --fresh 120
chk h1-old-ok-without-fresh 0 '发现 0 项' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo "## [2026-11-18 11:40] 全局者 — 决策"; echo "x"; echo; full_block "$SHA" "2026-11-18 11:00"; } > "$PROJ/context.md"
chk h1-before-previous 3 'H1 交接块时间.*早于上一条' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo "## [2026-11-18 11:40 CST] 全局者 — 决策"; echo "x"; echo; full_block "$SHA" "2026-11-18 11:00"; } > "$PROJ/context.md"
chk h1-different-tz-not-compared 0 '发现 0 项' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo "## [2026-13-45 99:99] 工作者 — x"; echo "**完成情况：** 提交：无（只读调研）"; } > "$PROJ/context.md"
chk h1-unparseable 3 'H1 标题里的时间戳解析不了' -- --now "$NOW"

# ---- H2 ----
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed 's/提交：`[0-9a-f]*`；/做了 X；/'; } > "$PROJ/context.md"
chk h2-no-commit-line 3 'H2 「完成情况」里没有「提交' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed 's/提交：`[0-9a-f]*`；/提交：无（只读调研，没有文件改动）；/'; } > "$PROJ/context.md"
chk h2-no-commit-with-reason-ok 0 '发现 0 项' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "deadbee" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h2-bogus-sha 3 'H2 提交 `deadbee` 不是这个仓库里的 commit' -- --now "$NOW"
chk h2-bogus-sha-no-git 0 '跳过 .*H2 提交 sha 与祖先关系' -- --now "$NOW" --no-git
(cd "$PROJ" && git checkout -q -b side && echo b > g.txt && git add g.txt && git commit -qm side && git checkout -q - ) ; SIDE=$(cd "$PROJ" && git rev-parse --short side)
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SIDE" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h2-not-ancestor 3 "H2 提交 \`$SIDE\` 不是 HEAD 的祖先" -- --now "$NOW"

# ---- H3 / H4 ----
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | grep -v 'spec 修正'; } > "$PROJ/context.md"
chk h3-missing-spec 3 'H3 完成阶段块缺「spec 修正」' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | grep -v '偏离原计划\|未解决的疑虑'; } > "$PROJ/context.md"
chk h3-missing-keywords 3 'H3 「关键决策点」之后缺：偏离原计划、未解决的疑虑' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | grep -v '闸门结果\|单测'; } > "$PROJ/context.md"
chk h3-missing-gate-label 3 'H3 完成阶段块缺「闸门结果」' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed 's/ —— rc=0；/ —— 本轮通过；/'; } > "$PROJ/context.md"
chk h4-no-rc 3 'H4 「闸门结果」不是「无」，却一处 rc=' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed '/单测/d; s/^\*\*闸门结果：\*\*$/**闸门结果：** 无/'; } > "$PROJ/context.md"
chk h4-gate-none-ok 0 '发现 0 项' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed 's/ —— rc=0；/ —— rc = 1；/'; } > "$PROJ/context.md"
chk h4-rc-with-spaces-ok 0 '发现 0 项' -- --now "$NOW"

# ---- H5 ----
printf '# 项目\n%s## 本 Phase 历史\n\n## [2026-11-18 11:30] 工作者 → 全局者\n**问题：** a\n**已尝试：** b\n**需要决策：** c\n**附带变动：** 无\n**spec 修正：** 无\n' "$(state)" > "$PROJ/context.md"
chk h5-ok 0 '非完成阶段格式.*发现 0 项' -- --now "$NOW"
printf '# 项目\n%s## 本 Phase 历史\n\n## [2026-11-18 11:30] 工作者 → 全局者\n**问题：** a\n**需要决策：** c\n' "$(state)" > "$PROJ/context.md"
chk h5-missing-tried 3 'H5 .*缺「已尝试」' -- --now "$NOW"

# ---- H6 ----
{ echo "# 项目"; printf '## 当前状态\n**阶段:** P\n**未验证的前提:** 无\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h6-missing-backlog 3 'H6 .*没有「backlog」' -- --now "$NOW"
{ echo "# 项目"; printf '## 当前状态\n**阶段:** P\n**backlog(未决项):** 无\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h6-missing-premise 3 'H6 .*没有「未验证的前提」' -- --now "$NOW"
# 「未验证的前提」只出现在历史段、不在当前状态段：不算
{ echo "# 项目"; printf '## 当前状态\n**阶段:** P\n\n'; echo "## 本 Phase 历史"; echo "未验证的前提 backlog"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h6-only-in-history-not-counted 3 'H6' -- --now "$NOW"

# 模板原样的「当前状态」：只有 HTML 注释（注释里写着「backlog 与未验证的前提」），没有条目行 → 必须报（SMOKE-wp5 F1）
TPL="$HERE/../../templates/context.md"
tpl_state() { awk '/^## 当前状态/{f=1} f&&/^## /&&!/^## 当前状态/{exit} f' "$TPL"; }
{ echo "# 项目"; tpl_state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h6-template-comment-only 3 'H6 .*没有「backlog」' -- --now "$NOW"
chk h6-template-comment-only-premise 3 'H6 .*没有「未验证的前提」' -- --now "$NOW"
# 多行注释里行首写着标签行：仍是注释，不算
{ echo "# 项目"; printf '## 当前状态\n<!-- 示例：\n**未验证的前提:** 无\n**backlog(未决项):** 无\n-->\n**阶段:** P\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h6-label-inside-comment-not-counted 3 'H6 .*没有「backlog」' -- --now "$NOW"
# 正文里顺口提到这两个词（不是行首标签）：不算
{ echo "# 项目"; printf '## 当前状态\n**阶段:** P\n等用户决定要不要接受 backlog 里的方案\nbacklog 里的方案见下\n未验证的前提另见历史\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h6-prose-mention-not-counted 3 'H6 .*没有「backlog」' -- --now "$NOW"
# 条目行写成列表项、全角冒号、标签后带括号：都算
{ echo "# 项目"; printf '## 当前状态\n<!-- 注释 -->\n**阶段:** P\n- 未验证的前提:无\n- backlog:无\n- 最终评判:无外部评判：使用者 = 用户本人，当场用\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h6-bullet-lines-pass 0 '发现 0 项' -- --now "$NOW"
{ echo "# 项目"; printf '## 当前状态\n**未验证的前提：** 无\n**backlog(未决项)：** 无\n**最终评判：** 见 `docs/outcome-chain.md`\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h6-fullwidth-colon-pass 0 '发现 0 项' -- --now "$NOW"
{ echo "# 项目"; printf '## 当前状态\n<!-- 注释 -->\n'; printf '**未验证的前提:**\n- [ ] x\n**backlog(未决项):**\n- [ ] y\n**最终评判:** _待开工确认_\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h6-template-filled-pass 0 '发现 0 项' -- --now "$NOW"

# ---- H7 ----
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
echo x >> "$PROJ/f.txt"
chk h7-dirty 3 'H7 有 1 个文件未提交.*f.txt' -- --now "$NOW"
chk h7-dirty-skipped-no-git 0 '跳过 .*H7' -- --now "$NOW" --no-git
(cd "$PROJ" && git checkout -q f.txt); echo "x" > "$PROJ/sessions.md"; echo "# ctx-archive" > "$PROJ/context_history.md"
chk h7-ctx-and-sessions-ok 0 '发现 0 项' -- --now "$NOW"

# ---- H8 ----
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; echo "workflow-mode: competition"; } > "$PROJ/context.md"
chk h8-mode-line-in-block 3 'H8 交接块第 [0-9]+ 行以 workflow-mode' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; echo "  Workflow_Mode：competition"; } > "$PROJ/context.md"
chk h8-near-miss-too 3 'H8' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; echo "模式：competition，见 workflow-mode 行"; } > "$PROJ/context.md"
chk h8-prose-mention-ok 0 '发现 0 项' -- --now "$NOW"
{ echo "# 项目"; printf "## 当前状态\nworkflow-mode: competition\n**未验证的前提:** 无\n**backlog(未决项):** 无\n$FINAL\n"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk h8-real-mode-line-in-current-state-ok 0 '发现 0 项' -- --now "$NOW"

# ---- 取最后一条工作者条目 ----
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; printf '## [2026-11-18 09:00] 工作者 — 旧块\n**完成情况：** 没写提交\n\n'; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
rm -f "$PROJ/sessions.md" "$PROJ/context_history.md"
chk last-worker-block-wins 0 '发现 0 项' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; printf '\n## [2026-11-18 11:45] 全局者 — 放行\n放行到 `%s`\n' "$SHA"; } > "$PROJ/context.md"
chk a8-overseer-entry-after-worker-block-reported 3 'H0 最后一条工作者条目.*之后已有全局者条目.*没有新的工作者交接块' -- --now "$NOW"

# ---- 范围算不出 / 用法 ----
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo "## [2026-11-18 11:45] 全局者 — 决策"; } > "$PROJ/context.md"
chk no-worker-entry 1 '没有工作者条目' -- --now "$NOW"
{ echo "# 项目"; echo "## 本 Phase 历史"; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk no-current-state 1 '没有「## 当前状态」' -- --now "$NOW"
chk missing-file 1 '找不到' -- nope.md
chk bad-flag 2 'handoff-check' -- --bogus
chk bad-now 2 'handoff-check' -- --now notatime
chk two-paths 2 'handoff-check' -- a.md b.md


# ======================= 复查第 1 轮（A4 与建议项）=======================
mkproj
# ---- A4a：代码围栏里的 `## ` 行不当条目边界（git status -sb 的第一行就是 ## main...origin/main）----
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo
  full_block "$SHA" "2026-11-18 11:30" | sed '/^\*\*闸门结果/,/^\*\*spec/{/^\*\*spec/!b};/^\*\*spec 修正/i\
```\
## main...origin/main\
 M f.txt\
```'
} > "$PROJ/context.md"
chk a4-fenced-hash-line-not-a-boundary 0 '发现 0 项' -- --now "$NOW"
# 围栏里的 ## 之后还有 spec 修正 / 关键决策点：截断就会误报 H3
nochk a4-no-false-h3 '⚠ H3' -- --now "$NOW"
# 反例：围栏外的真 `## ` 行仍然截断（后面的内容不算这个块）
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed '/^\*\*spec 修正/i\
## 随手写的二级标题'; } > "$PROJ/context.md"
chk a4-real-heading-still-truncates 3 'H3 完成阶段块缺「spec 修正」' -- --now "$NOW"
# 围栏里的假标题行（形如 `## [时间] 工作者`）不被当成「最后一条工作者条目」
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; printf '```\n## [2026-11-18 11:59] 工作者 — 示例里的\n```\n'; } > "$PROJ/context.md"
chk a4-fenced-fake-header-ignored 0 '11:30' -- --now "$NOW"

# ---- A4b：git 在 context.md 所在目录跑，不在当前目录 ----
mkproj; OTHER=$PROJ; (cd "$OTHER" && echo o > only-other.txt && git add only-other.txt && git commit -qm other-only); OSHA=$(cd "$OTHER" && git rev-parse --short HEAD)   # 另一个仓库：context.md 在这里，提交 $OSHA 只存在于这个仓库
mkproj; MINE=$PROJ; (cd "$MINE" && echo m > only-mine.txt && git add only-mine.txt && git commit -qm mine-only); SHA=$(cd "$MINE" && git rev-parse --short HEAD)   # 当前目录的仓库：没有 $OSHA；$SHA 只存在于这里
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$OSHA" "2026-11-18 11:30"; } > "$OTHER/context.md"
PROJ=$MINE; chk a4-git-runs-in-context-dir 0 '发现 0 项' -- "$OTHER/context.md" --now "$NOW"
# 反过来：sha 只在当前目录的仓库里，context.md 在别处 → 报 H2（查的是 context.md 所在仓库）
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$OTHER/context.md"
chk a4-wrong-repo-sha-reported 3 'H2 提交' -- "$OTHER/context.md" --now "$NOW"
# 工作树：当前目录脏、context.md 所在仓库干净 → H7 不报
echo x >> "$MINE/f.txt"; { echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$OSHA" "2026-11-18 11:30"; } > "$OTHER/context.md"
chk a4-h7-checks-context-repo-not-cwd 0 '发现 0 项' -- "$OTHER/context.md" --now "$NOW"
(cd "$MINE" && git checkout -q f.txt)

# ---- B3：H7 只对完成阶段块查（非完成块 + 脏工作树不报）----
mkproj
printf '# 项目\n%s## 本 Phase 历史\n\n## [2026-11-18 11:30] 工作者 → 全局者\n**问题：** a\n**已尝试：** b\n**需要决策：** c\n' "$(state)" > "$PROJ/context.md"
echo wip >> "$PROJ/f.txt"
chk b3-noncomplete-dirty-tree-no-h7 0 '发现 0 项' -- --now "$NOW"
nochk b3-noncomplete-no-h7-line 'H7 有' -- --now "$NOW"
chk b3-noncomplete-says-h7-skipped 0 '跳过 [0-9]+ 项（.*H7 工作树（非完成阶段块不查' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk b3-complete-dirty-tree-still-h7 3 'H7 有 1 个文件未提交' -- --now "$NOW"
(cd "$PROJ" && git checkout -q f.txt)

# ---- A'：H4 ----
# 「无（原因）」写法与 H2 一致，视为没有闸门
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed '/单测/d; s/^\*\*闸门结果：\*\*$/**闸门结果：** 无（只读调研，没有可跑的闸门）/'; } > "$PROJ/context.md"
chk ap-h4-none-with-reason-ok 0 '发现 0 项' -- --now "$NOW"
# 闸门输出里有粗体短语，不能在那里截断、漏掉后面的 rc=
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo
  full_block "$SHA" "2026-11-18 11:30" | sed 's/^- 单测（可重跑）：.*$/**说明：** 下面是原始输出\
- 单测（可重跑）：`bash t.sh` —— rc=0；本轮通过/'; } > "$PROJ/context.md"
chk ap-h4-bold-phrase-inside-gate-does-not-truncate 0 '发现 0 项' -- --now "$NOW"

# ---- A'：H1 时区后缀 ----
export TZ=Asia/Shanghai
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 04:00 UTC"; } > "$PROJ/context.md"      # = 本机 12:00
chk ap-h1-utc-suffix-converted-not-future 0 '发现 0 项' -- --now "$NOW" --fresh 120
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 12:00 UTC"; } > "$PROJ/context.md"      # = 本机 20:00，真的在未来
chk ap-h1-utc-suffix-real-future-caught 3 'H1 交接块时间.*UTC.*晚于现在' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30 +08:00"; } > "$PROJ/context.md"
chk ap-h1-offset-suffix-ok 0 '发现 0 项' -- --now "$NOW" --fresh 120
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 19:00 CST"; } > "$PROJ/context.md"
chk ap-h1-ambiguous-suffix-not-compared 0 '跳过 [0-9]+ 项（H1 与现在比较（标题时区后缀「CST」认不出' -- --now "$NOW" --fresh 120
unset TZ


# ---- A8：最后一条工作者条目之后已有别的条目 → 落回旧块，要报 ----
mkproj
# 上一轮已通过的旧块 + 全局者放行 + 工作者这一轮忘了写 / 标题写错
oldblk() { full_block "$SHA" "2026-11-18 09:00"; printf '\n## [2026-11-18 09:30] 全局者 — 放行\n放行到 `%s`\n\n' "$SHA"; }
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; oldblk; } > "$PROJ/context.md"
chk a8-forgot-new-block 3 'H0 .*之后已有全局者条目' -- --now "$NOW"
chk a8-forgot-new-block-also-without-fresh 3 'H0' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; oldblk; full_block "$SHA" "2026-11-18 11:30" | sed 's/^## \[\(.*\)\] 工作者/## [\1] 做完了/'; } > "$PROJ/context.md"
chk a8-title-without-role 3 'H0 .*像交接块的标题，但认不出是工作者条目' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; oldblk; full_block "$SHA" "2026-11-18 11:30" | sed 's/^## \[\(.*\)\] 工作者/#### [\1] 工作者/'; } > "$PROJ/context.md"
chk a8-four-hashes 3 'H0 .*认不出是工作者条目' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; oldblk; full_block "$SHA" "2026-11-18 11:30" | sed 's/^## \[\(.*\)\] 工作者/## \1 工作者/'; } > "$PROJ/context.md"
chk a8-missing-brackets 3 'H0 .*认不出是工作者条目' -- --now "$NOW"
# 正常：全局者放行之后，工作者写了格式正确的新块 → 不报 H0
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; oldblk; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk a8-new-block-ok 0 '发现 0 项' -- --now "$NOW"
nochk a8-new-block-no-h0 '⚠ H0' -- --now "$NOW"
# 围栏里像标题的行不算
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; printf '```\n#### [2026-11-18 11:59] 示例\n```\n'; } > "$PROJ/context.md"
chk a8-fenced-example-heading-ignored 0 '发现 0 项' -- --now "$NOW"


# ======================= 2026-11 项目模式修订：H6「最终评判」、H9 闸门清单覆盖 =======================
mkproj
NOFINAL() { printf '## 当前状态\n**阶段:** P\n**未验证的前提:** 无\n**backlog(未决项):** 无\n%s\n' "${1:-}"; }
# H6：缺「最终评判」→ 骨架候选期间只提示、不计入 rc（存量项目升级后工作者无权补写，不能卡死交接）
{ echo "# 项目"; NOFINAL; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h6-final-missing-rc-unaffected 0 'ℹ H6 .*没有「最终评判」这一行（只提示，不计入退出码）：工作者照常交接，在『未解决的疑虑』里写明，由全局者补' -- --now "$NOW"
chk p-h6-final-missing-summary 0 '发现 0 项；提示 1 项（不计入退出码）' -- --now "$NOW"
nochk p-h6-final-missing-not-a-finding '⚠ H6' -- --now "$NOW"
# 缺「最终评判」不掩盖别的发现：另缺 backlog 时仍是 3
{ echo "# 项目"; printf '## 当前状态\n**未验证的前提:** 无\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h6-final-missing-plus-backlog 3 '⚠ H6 .*没有「backlog」' -- --now "$NOW"
# 只在注释里 / 正文顺口提到：不算（照样印提示）
{ echo "# 项目"; NOFINAL '<!-- **最终评判：** 示例 -->
最终评判还没定'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h6-final-in-comment-or-prose-not-counted 0 'ℹ H6 .*没有「最终评判」' -- --now "$NOW"
# 模板预置值「_待开工确认_」通过（否则工作者交接被卡死而无权补写）
{ echo "# 项目"; NOFINAL '**最终评判：** _待开工确认_'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h6-final-preset-passes 0 '发现 0 项' -- --now "$NOW"
# 模板 context.md 原样的「当前状态」带着预置行：H6 不报「最终评判」（另两行照旧报）
{ echo "# 项目"; tpl_state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
nochk p-h6-template-has-final-preset 'H6 「## 当前状态」里没有「最终评判」' -- --now "$NOW"
chk p-h6-template-still-reports-others 3 'H6 .*没有「backlog」' -- --now "$NOW"
# 两种取值都通过
for v in '见 `docs/outcome-chain.md`' '见 `docs/outcome-chain.md`；读回：线上响应头里的 CSP' '无外部评判：使用者 = 用户本人，当场用'; do
  { echo "# 项目"; NOFINAL "**最终评判：** $v"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
  chk "p-h6-final-value-ok[$v]" 0 '发现 0 项' -- --now "$NOW"
done

# H9：没有闸门清单 → 跳过并说明
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-no-list-skipped 0 '跳过 .*H9 闸门清单覆盖（「当前状态」里没有「闸门清单」这一行' -- --now "$NOW"
GL='**闸门清单：**
- `bash t.sh`（可重跑）—— 立于 Phase 1
- `npm run lint`（可重跑）—— 立于 Phase 2
- ❌ 已撤：`python3 old.py` —— 被 t.sh 覆盖，Phase 2 全局者批准'
# 清单里两条未撤，闸门结果只跑了一条 → 3，列出漏的那条；撤掉的不算
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-missing-cmd 3 'H9 「闸门结果」没覆盖「闸门清单」里未撤的命令：`npm run lint`' -- --now "$NOW"
nochk p-h9-retired-not-required 'H9 .*old\.py' -- --now "$NOW"
nochk p-h9-present-cmd-not-listed 'H9 .*`bash t\.sh`' -- --now "$NOW"
# 两条都跑了 → 通过
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed 's/^- 单测（可重跑）.*$/&\
- lint（可重跑）：`npm run lint` —— rc=0；本轮通过；上一轮通过/'; } > "$PROJ/context.md"
chk p-h9-all-covered 0 '查了 .*H9 闸门清单覆盖.*发现 0 项' -- --now "$NOW"
# 闸门结果写「无」而清单非空 → 3
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed '/单测/d; s/^\*\*闸门结果：\*\*$/**闸门结果：** 无/'; } > "$PROJ/context.md"
chk p-h9-gate-none-but-list 3 'H9 .*`bash t\.sh`、`npm run lint`' -- --now "$NOW"
# 命令只出现在交接块别处（不在闸门结果里）→ 仍算没覆盖
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed 's/^- 未解决的疑虑：无$/- 未解决的疑虑：`npm run lint` 没跑/'; } > "$PROJ/context.md"
chk p-h9-cmd-elsewhere-not-counted 3 'H9 .*`npm run lint`' -- --now "$NOW"
# 清单写成指针，溢出到 docs/gates.md
mkdir -p "$PROJ/docs"; printf '# 闸门清单\n- `bash t.sh`（可重跑）\n- `make e2e`（不可重跑）\n' > "$PROJ/docs/gates.md"
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
**闸门清单：** 见 \`docs/gates.md\`"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
(cd "$PROJ" && git add docs/gates.md && git commit -qm gates); SHA=$(cd "$PROJ" && git rev-parse --short HEAD)
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
**闸门清单：** 见 \`docs/gates.md\`"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-overflow-file 3 'H9 .*`make e2e`' -- --now "$NOW"
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
**闸门清单：** 见 \`docs/nope.md\`"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-overflow-missing-file 3 'H9 「闸门清单」指向 `docs/nope.md`，这个文件不存在' -- --now "$NOW"
# 闸门清单「无」→ 通过
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
**闸门清单：** 无"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-list-none 0 '发现 0 项' -- --now "$NOW"
# 非完成阶段块不查 H9
printf '# 项目\n%s\n%s\n## 本 Phase 历史\n\n## [2026-11-18 11:30] 工作者 → 全局者\n**问题：** a\n**已尝试：** b\n**需要决策：** c\n' "$(state)" "$GL" > "$PROJ/context.md"
chk p-h9-noncomplete-skipped 0 '跳过 .*H9 闸门清单覆盖（非完成阶段块不查）' -- --now "$NOW"
# HTML 注释里的「闸门清单」不算
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")"'
<!-- **闸门清单：**
- `make all` -->'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-list-in-html-comment-skipped 0 '跳过 .*H9 闸门清单覆盖（「当前状态」里没有' -- --now "$NOW"

# ---- 围栏屏蔽、指针判定、清单边界、缺反引号、截断、覆盖判定 ----
# 代码围栏里的「闸门清单」不算（示例不能冒充清单）
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")"'
```
**闸门清单：**
- `make all`
```'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-list-in-fence-skipped 0 '跳过 .*H9 闸门清单覆盖（「当前状态」里没有' -- --now "$NOW"
# H6 同样屏蔽围栏：backlog 只出现在围栏示例里 → 报
{ echo "# 项目"; printf '## 当前状态\n**未验证的前提:** 无\n%b```\n**backlog(未决项):** 无\n```\n\n' "$FINAL"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h6-label-in-fence-not-counted 3 'H6 .*没有「backlog」' -- --now "$NOW"
# 溢出文件里的围栏和注释不算清单项
printf '# 闸门清单\n- `bash t.sh`（可重跑）\n<!-- - `make old` -->\n```\n- `make example`\n```\n' > "$PROJ/docs/gates.md"
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
**闸门清单：** 见 \`docs/gates.md\`"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-overflow-masks-fence-and-comment 0 '查了 .*H9 闸门清单覆盖.*发现 0 项' -- --now "$NOW" --no-git
# 同一行有别的说明、里面带 .md 路径：不是指针，照常读下面的列表
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
**闸门清单：**（规则见 \`.workflow/outcome.md\`）
- \`bash t.sh\`（可重跑）—— 立于 Phase 1"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-md-in-note-not-pointer 0 '查了 .*H9 闸门清单覆盖.*发现 0 项' -- --now "$NOW" --no-git
# 清单读到下一个常驻标签行为止：列表式的「- **最终评判：** 见 `docs/outcome-chain.md`」不是清单项
{ echo "# 项目"; printf '## 当前状态\n**未验证的前提:** 无\n**backlog(未决项):** 无\n**闸门清单：**\n- `bash t.sh`（可重跑）—— 立于 Phase 1\n- **最终评判：** 见 `docs/outcome-chain.md`\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-list-stops-at-resident-label 0 '查了 .*H9 闸门清单覆盖.*发现 0 项' -- --now "$NOW" --no-git
# 清单项缺反引号命令 → 报出来，但只提示、不计入 rc（全局者写的清单，工作者改不了）
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
**闸门清单：**
- \`bash t.sh\`（可重跑）
- pytest（可重跑）—— 立于 Phase 2"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk p-h9-item-without-backticks-reported 0 'ℹ H9 「闸门清单」里有项没有反引号包住的命令，核对不了（只提示，不计入退出码）：- pytest' -- --now "$NOW" --no-git
# 交接块标签写成「- **spec 修正：**」时，「闸门结果」照样在那里截断：写在「未解决的疑虑」里的命令不算覆盖
GL2='**闸门清单：**
- `bash t.sh`（可重跑）
- `npm run lint`（可重跑）'
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL2"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed 's/^\*\*spec 修正：\*\*/- **spec 修正：**/; s/^\*\*关键决策点：\*\*/- **关键决策点：**/; s/^- 未解决的疑虑：无$/- 未解决的疑虑：`npm run lint` 的结果待补/'; } > "$PROJ/context.md"
chk p-h9-gate-truncates-at-bullet-label 3 'H9 .*没覆盖.*`npm run lint`' -- --now "$NOW" --no-git
# 子串不算覆盖：清单是 `npm run lint`，闸门结果只有 `npm run lint -- src/a.js`
gate_with() { full_block "$SHA" "2026-11-18 11:30" | awk -v add="$1" '{print} /^- 单测（可重跑）/{print add}'; }
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL2"; echo "## 本 Phase 历史"; echo; gate_with '- lint：`npm run lint -- src/a.js` —— rc=0'; } > "$PROJ/context.md"
chk p-h9-substring-not-covered 3 'H9 .*没覆盖.*`npm run lint`' -- --now "$NOW" --no-git
# 「未跑」说法里出现的命令不算覆盖
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL2"; echo "## 本 Phase 历史"; echo; gate_with '- `npm run lint` 未跑，只跑了单测 rc=0'; } > "$PROJ/context.md"
chk p-h9-not-run-mention-not-covered 3 'H9 .*没覆盖.*`npm run lint`' -- --now "$NOW" --no-git
# 原始输出里作为一行命令的开头出现（其后是 shell 记号）→ 覆盖；结果里有「skipped」不影响
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL2"; echo "## 本 Phase 历史"; echo; gate_with '```
$ npm run lint 2>&1 | tail -1; echo rc=$?
rc=0
```'; } > "$PROJ/context.md"
chk p-h9-command-line-start-covered 0 '查了 .*H9 闸门清单覆盖.*发现 0 项' -- --now "$NOW" --no-git
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL2"; echo "## 本 Phase 历史"; echo; gate_with '- lint：`npm run lint` —— rc=0；12 passed, 3 skipped'; } > "$PROJ/context.md"
chk p-h9-skipped-count-still-covered 0 '查了 .*H9 闸门清单覆盖.*发现 0 项' -- --now "$NOW" --no-git

# ---- 清单边界与跳过：只认真正的常驻标签行结束清单；只有项首 ❌ 才跳过 ----
st9() { { echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$1"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"; }
st9 '**闸门清单：**
- `bash t.sh`（可重跑）
- **lint：** `npm run lint`（可重跑）'
chk p-h9-bold-item-does-not-end-list 3 'H9 .*没覆盖.*`npm run lint`' -- --now "$NOW" --no-git
st9 '**闸门清单：**
- `bash t.sh`（可重跑）
- 工作模式检查：`npm run lint`（可重跑）'
chk p-h9-label-prefix-item-does-not-end-list 3 'H9 .*没覆盖.*`npm run lint`' -- --now "$NOW" --no-git
st9 '**闸门清单：**
- `bash t.sh`（可重跑）
- 阶段：P'
chk p-h9-list-resident-item-ends-list 0 '发现 0 项' -- --now "$NOW" --no-git
nochk p-h9-list-resident-item-not-a-gate '没有反引号包住的命令' -- --now "$NOW" --no-git
st9 '**闸门清单：**
- `bash t.sh`（可重跑）
- `npm run lint`（测已撤订单）—— 立于 Phase 2'
chk p-h9-retired-word-in-body-not-retired 3 'H9 .*没覆盖.*`npm run lint`' -- --now "$NOW" --no-git
st9 '**闸门清单：**
- `bash t.sh`（可重跑）
- **❌ 已撤：** `python3 old.py` —— 被 t.sh 覆盖'
chk p-h9-bold-retired-skipped 0 '发现 0 项' -- --now "$NOW" --no-git
# ---- 指针与读不到清单项 ----
printf '# 闸门清单\n- `bash t.sh`（可重跑）\n- `make e2e`（不可重跑）\n- 注：都在根目录运行\n- 规则见 `.workflow/outcome.md`\n' > "$PROJ/docs/gates.md"
st9 '**闸门清单：** 见 `docs/gates.md`（共 2 条）'
chk p-h9-pointer-with-note-still-pointer 3 'H9 .*没覆盖.*`make e2e`' -- --now "$NOW" --no-git
nochk p-h9-overflow-ignores-notes-and-doc-refs '没有反引号|outcome\.md`' -- --now "$NOW" --no-git
st9 '**闸门清单：** 待定'
chk p-h9-no-pointer-no-items-noted 0 'ℹ H9 「闸门清单」这一行既不是溢出指针.*下面也读不到任何清单项（只提示，不计入退出码）' -- --now "$NOW" --no-git
st9 '**闸门清单：** `markdownlint README.md`'
nochk p-h9-inline-md-command-not-pointer '这个文件不存在' -- --now "$NOW" --no-git
chk p-h9-inline-md-command-noted 0 'ℹ H9 「闸门清单」这一行既不是溢出指针' -- --now "$NOW" --no-git

# ---- 「闸门结果」截断：跳过围栏；认编号列表写法 ----
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL2"; echo "## 本 Phase 历史"; echo; gate_with '```
**完成情况：** 这是被测脚本的输出，不是交接块的标签
```
- lint：`npm run lint` —— rc=0'; } > "$PROJ/context.md"
chk p-gate-truncation-skips-fence 0 '查了 .*H9 闸门清单覆盖.*发现 0 项' -- --now "$NOW" --no-git
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL2"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30" | sed 's/^\*\*spec 修正：\*\*/2. **spec 修正：**/; s/^\*\*关键决策点：\*\*/3. **关键决策点：**/; s/^- 未解决的疑虑：无$/- 未解决的疑虑：`npm run lint` 的结果待补/'; } > "$PROJ/context.md"
chk p-gate-truncates-at-numbered-label 3 'H9 .*没覆盖.*`npm run lint`' -- --now "$NOW" --no-git
# ---- 「未跑」只看命令之后；命令本身含 not run 不影响 ----
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
**闸门清单：**
- \`bash t.sh\`（可重跑）
- \`pytest -k \"not run_slow\"\`（可重跑）"; echo "## 本 Phase 历史"; echo; gate_with '- 快测：`pytest -k "not run_slow"` —— rc=0'; } > "$PROJ/context.md"
chk p-cmd-containing-not-run-covered 0 '查了 .*H9 闸门清单覆盖.*发现 0 项' -- --now "$NOW" --no-git
# ---- 无反引号写法：命令后跟 —、#、全角空格加说明也算覆盖 ----
for v in '- npm run lint —— rc=0' '$ npm run lint # 全量' '- npm run lint　全量，rc=0'; do
  { echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL2"; echo "## 本 Phase 历史"; echo; gate_with "$v"; } > "$PROJ/context.md"
  chk "p-bare-cmd-with-note-covered[$v]" 0 '查了 .*H9 闸门清单覆盖.*发现 0 项' -- --now "$NOW" --no-git
done

# 「未跑」写在命令之前（「未跑：`cmd`」）同样不算覆盖：判「未跑」时先去掉该行所有反引号片段，再在剩余文字里找，不分前后
{ echo "# 项目"; NOFINAL "$(printf '%b' "$FINAL")
$GL2"; echo "## 本 Phase 历史"; echo; gate_with '- 未跑：`npm run lint`（环境缺 node）'; } > "$PROJ/context.md"
chk p-not-run-before-cmd-not-covered 3 'H9 .*没覆盖.*`npm run lint`' -- --now "$NOW" --no-git

# ======================= 2026-11 总复盘修补 S6：H6「最终评判」取值的三条提示（只提示，不计入退出码） =======================
mkproj
# MODE 为空 = 不写模式行
fin() { # $1=最终评判取值  $2=模式（可空）
  { echo "# 项目"; NOFINAL "**最终评判：** $1"; [ -n "${2:-}" ] && printf '### 工作模式\nworkflow-mode: %s\n\n' "$2"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
}
# ① 预置值未改：命中 / 不命中
fin '_待开工确认_' competition
chk s6-preset-hint 0 'ℹ H6 「最终评判」还是模板预置值「_待开工确认_」（只提示，不计入退出码）' -- --now "$NOW"
chk s6-preset-hint-count 0 '发现 0 项；提示 1 项（不计入退出码）' -- --now "$NOW"
nochk s6-preset-skips-mode-and-file 'H6 「最终评判」的取值开头|H6 「最终评判」指向' -- --now "$NOW"
fin '无外部评判：使用者 = 用户本人，当场用' project
nochk s6-changed-no-preset-hint '预置值' -- --now "$NOW"
chk s6-project-none-clean 0 '发现 0 项$' -- --now "$NOW"
# ② 前缀与模式不符：每个模式各一对命中 / 不命中；没有模式行、模式行多于一行、值不认得都不查
# 下面建了未跟踪的 docs/，带 --no-git（不让 H7 掺进来）
mkdir -p "$PROJ/docs"; for f in outcome-chain external-baseline research-claim; do echo x > "$PROJ/docs/$f.md"; done
fin '见 `docs/outcome-chain.md`；读回：终评榜' competition
chk s6-mode-competition-mismatch 0 'ℹ H6 「最终评判」的取值开头和模式 competition 对不上（只提示，不计入退出码）：应以「见 `docs/external-baseline.md`」开头' -- --now "$NOW" --no-git
fin '见 `docs/external-baseline.md`；读回：终评榜' competition
nochk s6-mode-competition-ok '对不上' -- --now "$NOW" --no-git
fin '无外部评判：使用者 = 用户本人，当场用' research
chk s6-mode-research-mismatch 0 'ℹ H6 「最终评判」的取值开头和模式 research 对不上.*应以「见 `docs/research-claim.md`」开头' -- --now "$NOW" --no-git
fin '见 `docs/research-claim.md`；预留：锁定测试切分；已动用 0/1 次' research
nochk s6-mode-research-ok '对不上' -- --now "$NOW" --no-git
fin '见 `docs/external-baseline.md`；读回：终评榜' project
chk s6-mode-project-mismatch 0 'ℹ H6 .*模式 project 对不上.*应以「见 `docs/outcome-chain.md`」或「无外部评判」开头' -- --now "$NOW" --no-git
fin '见 `docs/outcome-chain.md`；读回：线上响应头里的 CSP' project
nochk s6-mode-project-ok '对不上' -- --now "$NOW" --no-git
fin '见 `docs/outcome-chain.md`；读回：终评榜' ''
nochk s6-no-mode-line-not-checked '对不上' -- --now "$NOW" --no-git
chk s6-no-mode-line-skip-said 0 '跳过 .*H6「最终评判」开头与模式对照（模式行没有）' -- --now "$NOW" --no-git
{ echo "# 项目"; NOFINAL '**最终评判：** 见 `docs/outcome-chain.md`'; printf 'workflow-mode: competition\nworkflow-mode: research\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
nochk s6-two-mode-lines-not-checked '对不上' -- --now "$NOW" --no-git
chk s6-two-mode-lines-skip-said 0 '跳过 .*H6「最终评判」开头与模式对照（模式行有 2 行）' -- --now "$NOW" --no-git
fin '见 `docs/outcome-chain.md`' hackathon
nochk s6-unknown-mode-not-checked '对不上' -- --now "$NOW" --no-git
chk s6-unknown-mode-skip-said 0 '跳过 .*H6「最终评判」开头与模式对照（模式行的值不认得）' -- --now "$NOW" --no-git
fin '见 `docs/outcome-chain.md`' project
nochk s6-known-mode-no-skip 'H6「最终评判」开头与模式对照' -- --now "$NOW" --no-git
# ③ 指向的 docs 文件不存在：命中 / 不命中（文件相对 context.md 所在目录）
rm "$PROJ/docs/research-claim.md"
fin '见 `docs/research-claim.md`；预留：锁定测试切分；已动用 0/1 次' research
chk s6-file-missing 0 'ℹ H6 「最终评判」指向的 docs/research-claim.md 不存在（只提示，不计入退出码）' -- --now "$NOW" --no-git
chk s6-file-missing-count 0 '发现 0 项；提示 1 项（不计入退出码）' -- --now "$NOW" --no-git
echo x > "$PROJ/docs/research-claim.md"
nochk s6-file-present '不存在' -- --now "$NOW" --no-git
SUB=$(mktemp -d -p "$T"); cp "$PROJ/context.md" "$SUB/"; rm "$PROJ/docs/research-claim.md"
chk s6-file-relative-to-context-dir 0 'H6 「最终评判」指向的 docs/research-claim.md 不存在' -- "$SUB/context.md" --now "$NOW" --no-git
# 三条都不进退出码：前缀不符 + 文件不存在 同时出现，rc 仍是 0、发现 0 项
fin '见 `docs/research-claim.md`；读回：终评榜' competition
chk s6-two-hints-rc0 0 '发现 0 项；提示 2 项（不计入退出码）' -- --now "$NOW" --no-git
# 提示不掩盖真正的发现：另缺 backlog 时仍是 3
{ echo "# 项目"; printf '## 当前状态\n**未验证的前提:** 无\n**最终评判：** _待开工确认_\n\n'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk s6-hint-plus-finding 3 '⚠ H6 .*没有「backlog」' -- --now "$NOW" --no-git

# ======================= S 返工 D1：「跨 Phase 关键约定」的「契约路径：」预置值未改（只提示，不计入退出码） =======================
mkproj
kp() { # $1=「跨 Phase 关键约定」节的正文
  { echo "# 项目"; state; printf '## 跨 Phase 关键约定\n\n%s\n\n' "$1"; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
}
kp '- 契约路径：无（_待开工确认_：开工确认时全局者改写，见 .workflow/outcome.md「契约路径」）'
chk d1-contract-preset-hint 0 'ℹ H6 「跨 Phase 关键约定」的「契约路径：」还是模板预置值（含「待开工确认」，只提示，不计入退出码）' -- --now "$NOW"
chk d1-contract-preset-count 0 '发现 0 项；提示 1 项（不计入退出码）' -- --now "$NOW"
kp '- 契约路径：`api/` `db/migrations/`（公开 API 与 schema）'
nochk d1-contract-glob-no-hint '契约路径：」还是模板预置值' -- --now "$NOW"
kp '- 契约路径：无（纯本地工具，没有别人依赖的面）'
nochk d1-contract-none-no-hint '契约路径：」还是模板预置值' -- --now "$NOW"
kp '<!-- - 契约路径：无（_待开工确认_） -->
- 契约路径：`api/`'
nochk d1-contract-preset-in-comment-not-counted '契约路径：」还是模板预置值' -- --now "$NOW"
kp '- 测试路径：`tests/`（契约路径还待开工确认）'
nochk d1-contract-prose-mention-not-counted '契约路径：」还是模板预置值' -- --now "$NOW"
{ echo "# 项目"; state; echo "## 本 Phase 历史"; echo; echo "- 契约路径：无（_待开工确认_）"; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
nochk d1-contract-outside-section-not-counted '契约路径：」还是模板预置值' -- --now "$NOW"
# 模板 context.md 原样：两处预置都提示（最终评判 + 契约路径），rc 照旧由别的项决定
{ cat "$HERE/../../templates/context.md" | sed -n '/^## 当前状态/,$p' | sed '/^## 本 Phase 历史/,$d'; echo "## 本 Phase 历史"; echo; full_block "$SHA" "2026-11-18 11:30"; } > "$PROJ/context.md"
chk d1-template-both-presets-hinted 3 'ℹ H6 「跨 Phase 关键约定」的「契约路径：」还是模板预置值' -- --now "$NOW"
chk d1-template-final-preset-hinted 3 'ℹ H6 「最终评判」还是模板预置值' -- --now "$NOW"

# ======================= S 返工 D4：② 前缀「见」与反引号之间的空白可有可无，反引号仍必填 =======================
mkproj; mkdir -p "$PROJ/docs"; for f in outcome-chain external-baseline research-claim; do echo x > "$PROJ/docs/$f.md"; done
fin '见`docs/external-baseline.md`；读回：终评榜' competition
nochk d4-no-space-ok '对不上' -- --now "$NOW" --no-git
fin '见　`docs/research-claim.md`；预留：锁定测试切分；已动用 0/1 次' research
nochk d4-fullwidth-space-ok '对不上' -- --now "$NOW" --no-git
fin '见docs/external-baseline.md；读回：终评榜' competition
chk d4-backtick-required 0 'ℹ H6 「最终评判」的取值开头和模式 competition 对不上' -- --now "$NOW" --no-git
fin '见`docs/outcome-chain.md`；读回：终评榜' competition
chk d4-no-space-still-checks-mode 0 'ℹ H6 「最终评判」的取值开头和模式 competition 对不上' -- --now "$NOW" --no-git

if [ "$fail" = 0 ]; then echo "checked $n cases: all passed"; else echo "checked $n cases: $fail failed"; exit 1; fi
