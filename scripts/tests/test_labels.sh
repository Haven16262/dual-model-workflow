#!/usr/bin/env bash
# Cross-file label consistency (2026-11 project-mode revision): labels written by one side and read by another must match verbatim.
# For each label: the files that must contain it, and the scripts that parse it must use the same string.
# Near-miss variants (full-width colon inside the label, synonyms) must not appear anywhere in templates/ or scripts/.
# Usage: bash test_labels.sh      Output: "checked N cases: all passed" or the failures; exit 1 on any failure.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT="$HERE/../.."
TPL="$ROOT/templates"; S="$ROOT/scripts"
n=0; fail=0
has() { # label file...
  local lab=$1; shift
  for f in "$@"; do
    n=$((n+1))
    if ! grep -qF -- "$lab" "$f"; then fail=$((fail+1)); echo "FAIL missing「$lab」in ${f#$ROOT/}"; fi
  done
}
none() { # regex (ERE) : must not appear in templates/ or scripts (tests excluded)
  n=$((n+1))
  local hits
  hits=$(grep -rnE -- "$1" "$TPL" "$S"/*.sh "$S"/*.py 2>/dev/null)
  if [ -n "$hits" ]; then fail=$((fail+1)); echo "FAIL variant /$1/ found:"; printf '%s\n' "$hits" | head -3 | sed "s|$ROOT/|    |"; fi
}
W="$TPL/WORKFLOW.md"; O="$TPL/.workflow/overseer.md"; A="$TPL/.claude/commands/as-overseer.md"; OC="$TPL/.workflow/outcome.md"
CT="$TPL/context.md"; CR="$TPL/.claude/agents/critic.md"; SK="$TPL/.workflow/templates/skeptic.md"; CP="$TPL/.workflow/competition.md"
RS="$TPL/.workflow/research.md"

# ---- labels × files ----
has '[事后:'           "$W" "$O" "$OC"
has '[赛后]'           "$W" "$O" "$OC" "$CP"
has '最终评判'          "$W" "$O" "$OC" "$CT" "$SK" "$S/handoff-check.py"
has '闸门清单'          "$W" "$O" "$OC" "$S/handoff-check.py"
has '契约路径'          "$O" "$A" "$OC" "$S/security-scan.sh"
has '契约面'            "$A" "$OC" "$CR" "$S/security-scan.sh"
has '契约兼容性'        "$O" "$A" "$OC" "$CR" "$S/security-scan.sh"
has '不可逆性'          "$O" "$A" "$OC" "$CR" "$S/security-scan.sh"
has '测试路径'          "$O" "$OC" "$S/gate-diff.sh"
has '【例外:闸门变更】'  "$O" "$OC"
has 'gate-diff.sh'      "$O" "$A" "$OC"
has '**最终评判：** _待开工确认_' "$CT" "$OC" "$S/handoff-check.py"
has '见 `docs/outcome-chain.md`；读回：<具体读什么>' "$W" "$OC" "$CT"
has '见 `docs/external-baseline.md`；读回：终评榜' "$W" "$OC" "$CT"
has '「最终评判」一行，写出读回渠道' "$O"
# research mode: the value body of the 最终评判 line is verbatim in all three places (+ research.md)
has '见 `docs/research-claim.md`；预留：<一句话>；已动用 <n>/<上限> 次' "$W" "$OC" "$CT" "$RS"
has '【例外:判据变更】'  "$RS"
has '【例外:对象替换】'  "$RS"
has '【例外:回归放行】'  "$O" "$RS"
has '【例外:终选偏离】'  "$CP"
has '.workflow/research.md' "$W" "$O" "$OC"
# research mode: which outcome.md sections apply — same clause in outcome.md and research.md
has '研究模式适用「最终评判」一行（取值见 `.workflow/research.md`）、「闸门清单」「闸门削弱预检」「契约路径」与「对面写验收」（仅 ① 并入闸门清单不适用）；「事后前提」、「phase 关闭」的读回不适用（不设读回渠道）；成败链与最终 review 改走 `.workflow/research.md`「交付结论」。' "$OC" "$RS"
has '同一契约面的相邻文件(diff 里没有的)要不要同步改' "$CR"
has '同一契约面的相邻文件（diff 里没有的）要不要同步改' "$OC"

# ---- the parsing scripts use the label string itself (not a paraphrase) ----
n=$((n+1)); grep -qF 'for name in ("未验证的前提", "backlog", "最终评判")' "$S/handoff-check.py" || { fail=$((fail+1)); echo "FAIL handoff-check H6 does not parse 最终评判 by name"; }
n=$((n+1)); grep -qF 'entry_re("闸门清单")' "$S/handoff-check.py" || { fail=$((fail+1)); echo "FAIL handoff-check H9 does not parse 闸门清单 by name"; }
n=$((n+1)); grep -qF 'read_globs "契约路径"' "$S/security-scan.sh" || { fail=$((fail+1)); echo "FAIL security-scan does not parse 契约路径 by name"; }
n=$((n+1)); grep -qF 'read_globs "测试路径"' "$S/gate-diff.sh" || { fail=$((fail+1)); echo "FAIL gate-diff does not parse 测试路径 by name"; }
# both scripts share one glob parser/matcher (written twice; must stay identical)
n=$((n+1))
fn() { awk '/^# ---- 读 context.md「## 跨 Phase 关键约定」/{f=1} /^(GLOBS|CGLOBS)=\$\(read_globs/{f=0} f' "$1"; }
if [ "$(fn "$S/gate-diff.sh")" != "$(fn "$S/security-scan.sh")" ] || [ -z "$(fn "$S/gate-diff.sh")" ]; then fail=$((fail+1)); echo "FAIL read_globs/path_match differ between gate-diff.sh and security-scan.sh"; fi

# gate-diff 的两档跳过标记列表：脚本头注释与 outcome.md 逐字相同
for tier in '第一档（任何文件）：' '第二档（只在测试路径上）：'; do
  n=$((n+1))
  want=$(grep -F -- "$tier" "$S/gate-diff.sh" | head -1 | sed "s/^.*$tier//")
  if [ -z "$want" ] || ! grep -qF -- "$tier$want" "$OC"; then fail=$((fail+1)); echo "FAIL gate-diff marker list「$tier」differs between gate-diff.sh and outcome.md"; fi
done

# ---- near-miss variants nowhere ----
none '\[事后：'
none '\[事后\]'
none '【例外：闸门变更'
none '【例外：判据变更'
none '【例外：对象替换'
none '【例外：终选偏离'
none '已用 <n>/'
none '例外:闸门(修改|调整|删除)'
none '闸门(列表|名单|清单表)'
none '(合约|契约)(目录|范围)：'
none '合约路径'
none '最终(评价|裁判|判定)：'
none '测试目录：'

if [ "$fail" -eq 0 ]; then echo "checked $n cases: all passed"; exit 0; fi
echo "checked $n cases: $fail failed"; exit 1
