#!/usr/bin/env bash
# Regression test for scripts/security-scan.sh (pre-review keyword scan; exit 0 clean / 1 hit / 2 did not run).
# Usage: bash test_security_scan.sh
# Output: "checked N cases: all passed" or the failures; exit 1 on any failure.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SCAN="$HERE/../security-scan.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1  # 不吃本机的全局钩子与配置
g() { git -C "$T/r" -c user.name=t -c user.email=t@t "$@" >/dev/null 2>&1; }
n=0; fail=0
c() { # name rc_want regex [args...]
  n=$((n+1))
  local name=$1 want=$2 re=$3; shift 3
  local out rc; out=$(cd "$T/r" && bash "$SCAN" "$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && printf '%s' "$out" | grep -qE -- "$re"; then :; else
    fail=$((fail+1)); echo "FAIL $name: rc=$rc want=$want re=$re"; printf '%s\n' "$out" | tail -3 | sed 's/^/    /'; fi
}
mkdir -p "$T/r"
c not_git    2 '不是 git 仓库'
g init -q
n=$((n+1)); out=$(cd "$T/r/.git" && bash "$SCAN" 2>&1); rc=$?
[ "$rc" = 2 ] && printf '%s' "$out" | grep -q '不在 git 工作树里' || { fail=$((fail+1)); echo "FAIL in_dotgit: rc=$rc $out"; }
c no_commit  2 'HEAD 不存在'
echo 'x = 1' > "$T/r/a.py"; g add a.py; g commit -qm base
base=$(git -C "$T/r" rev-parse HEAD)
c clean      0 '未命中'
c two_args   2 '只收 1 个参数' "$base" extra
c bad_ref    2 '不是一个 commit' nosuchref
c tree_ref   2 '不是一个 commit' "$base^{tree}"
c dash_ref   2 '不是一个 commit' --output=x
c empty_ref  2 '不是一个 commit' ''
c base_clean 0 '未命中' "$base"
echo 'TOKEN = 1' > "$T/r/new.py"
c untracked  1 'new\.py:1:'
rm "$T/r/new.py"; echo 'import subprocess' >> "$T/r/a.py"
c unstaged   1 'a\.py:2: subprocess'
g commit -qam second
c committed_no_base 0 '未命中'
c committed_base    1 'a\.py:2: subprocess' "$base"
c scope_base 1 "范围：仓库根；未提交改动 \\+ 未跟踪文件 \\+ $base\\.\\.HEAD" "$base"
mkdir -p "$T/r/sub"; echo 'x' > "$T/r/sub/y.py"; g add sub/y.py; g commit -qm sub
n=$((n+1)); out=$(cd "$T/r/sub" && bash "$SCAN" 2>&1); rc=$?
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q '范围：子树 sub/；' || { fail=$((fail+1)); echo "FAIL scope_sub: rc=$rc $out"; }
echo 'password: x' > "$T/r/notes.md"
c md_excluded 0 '未命中'

# ---- 2026-11 项目模式修订：契约面（`契约路径：` 在 context.md「跨 Phase 关键约定」）----
rm -f "$T/r/notes.md"
c contract_unset_scope 1 '契约路径：context.md 里没有，未查' "$base"
mkdir -p "$T/r/api" "$T/r/db"
printf 'def get_user(uid):\n    return uid\n\ndef list_users():\n    return []\n' > "$T/r/api/handlers.py"
printf '# ctx\n## 当前状态\n**阶段:** P\n\n## 跨 Phase 关键约定\n- 契约路径：`api/` `db/migrations/` `*.proto` `docs/api/`（公开 API、schema、对外文档）\n\n## 本 Phase 历史\n- 契约路径：`src/`（历史里提到的不算）\n' > "$T/r/context.md"
g add -A; g commit -qm contract; cbase=$(git -C "$T/r" rev-parse HEAD)
c contract_scope_line 0 '契约路径：4 条 glob' "$cbase"
# 纯删除导出函数（没有新增行，关键词扫描扫不到）→ 1
python3 - "$T/r/api/handlers.py" <<'PY2'
import sys; p=sys.argv[1]; s=open(p).read(); s=s.split("\ndef list_users")[0]+"\n"; open(p,"w").write(s)
PY2
g commit -qam rmfn
c contract_pure_deletion 1 '契约面：api/handlers\.py（匹配 api/）' "$cbase"
c contract_mentions_critic_dims 1 '契约兼容性.*不可逆性' "$cbase"
# 历史段里的 `src/` 不算契约路径
mkdir -p "$T/r/src"; echo 'x = 1' > "$T/r/src/m.py"; g add -A; g commit -qm src; b2=$(git -C "$T/r" rev-parse HEAD)
echo 'y = 2' >> "$T/r/src/m.py"; g commit -qam src2
c contract_history_mention_ignored 0 '未命中' "$b2"
# 删除契约路径下的文件 → 1
g rm -q api/handlers.py; g commit -qm del
c contract_file_deleted 1 '契约面：api/handlers\.py' "$b2"
# 改名移出契约路径（旧路径匹配）→ 1
mkdir -p "$T/r/db/migrations"; echo 'create index i;' > "$T/r/db/migrations/001.sql"; g add -A; g commit -qm mig; b3=$(git -C "$T/r" rev-parse HEAD)
g mv db/migrations/001.sql old_001.sql; g commit -qm mv
c contract_renamed_out 1 '契约面：db/migrations/001\.sql' "$b3"
# 未跟踪文件落在契约路径 → 1（不带 base 也扫）
b4=$(git -C "$T/r" rev-parse HEAD); echo 'message M {}' > "$T/r/schema.proto"
c contract_untracked 1 '契约面：schema\.proto（匹配 \*\.proto）' "$b4"
rm "$T/r/schema.proto"
# glob 不对当前目录展开：目录里有 a.proto 时 `*.proto` 仍是 glob，b.proto 照样命中
echo 'x' > "$T/r/a.proto"; g add a.proto; g commit -qm aproto; b4=$(git -C "$T/r" rev-parse HEAD); echo 'y' > "$T/r/b.proto"
c contract_glob_not_expanded 1 '契约面：b\.proto（匹配 \*\.proto）' "$b4"
rm "$T/r/b.proto"
# .md 不排除（契约路径下的文档也算）
mkdir -p "$T/r/docs/api"; echo '# v1' > "$T/r/docs/api/v1.md"; g add -A; g commit -qm doc
c contract_md_not_excluded 1 '契约面：docs/api/v1\.md' "$b4"
b5=$(git -C "$T/r" rev-parse HEAD)
c contract_outside_clean 0 '未命中' "$b5"
# 子目录项目：路径相对项目根（当前目录）
# 解析不出 glob → 2；写「无」→ 不查、照常
cp "$T/r/context.md" "$T/ctx.bak"
printf '# ctx\n## 跨 Phase 关键约定\n- 契约路径：待定\n' > "$T/r/context.md"
c contract_unparseable 2 '契约路径.*解析不出' "$b5"
printf '# ctx\n## 跨 Phase 关键约定\n- 契约路径：\n' > "$T/r/context.md"
c contract_empty 2 '契约路径.*解析不出' "$b5"
printf '# ctx\n## 跨 Phase 关键约定\n**契约路径：** 无\n' > "$T/r/context.md"
c contract_none 0 '契约路径：无' "$b5"
# 注释里的不算
printf '# ctx\n## 跨 Phase 关键约定\n<!-- 契约路径：`docs/` -->\n' > "$T/r/context.md"
c contract_in_comment_ignored 0 '契约路径：context.md 里没有' "$b5"
cp "$T/ctx.bak" "$T/r/context.md"
# 关键词命中与契约面命中同时出现：两类都列
mkdir -p "$T/r/api"; echo 'import subprocess' > "$T/r/api/new.py"
c contract_and_keyword 1 'api/new\.py:1: ?subprocess' "$b5"
c contract_and_keyword_both 1 '契约面：api/new\.py' "$b5"
rm "$T/r/api/new.py"

# 粗体标签 + globstar：glob 里的 ** 不被删掉（删掉会变成 /schema.proto、api//v1.yaml 永不匹配，或空串报 2）
mkdir -p "$T/r/svc/x/api/v2/v1"; echo 'a' > "$T/r/svc/x/schema.proto"; echo 'b' > "$T/r/svc/x/api/v2/v1/v1.yaml"; g add -A; g commit -qm gs; b6=$(git -C "$T/r" rev-parse HEAD)
printf '# ctx\n## 跨 Phase 关键约定\n- **契约路径：** `**/schema.proto` `api/**/v1.yaml`\n' > "$T/r/context.md"; g add context.md; g commit -qm ctxgs; b6=$(git -C "$T/r" rev-parse HEAD)
echo 'c' >> "$T/r/svc/x/schema.proto"
c contract_globstar_kept 1 '契约面：svc/x/schema\.proto（匹配 \*\*/schema\.proto）' "$b6"
git -C "$T/r" checkout -q -- svc/x/schema.proto
printf '# ctx\n## 跨 Phase 关键约定\n- **契约路径：** `**`\n' > "$T/r/context.md"
c contract_globstar_only 1 '契约路径：1 条 glob' "$b6"
git -C "$T/r" checkout -q -- context.md

# 内容行以 "++ " 开头（diff 里是 "+++ …"）不能改写文件名，也不能被跳过不扫
b7=$(git -C "$T/r" rev-parse HEAD)
printf '++ b/fake.py\nimport subprocess\n++ subprocess\n' > "$T/r/a2.py"; g add a2.py; g commit -qm pp
c plusplus_line_not_header 1 'a2\.py:2: subprocess' "$b7"
c plusplus_line_still_scanned 1 'a2\.py:3: subprocess' "$b7"

# 注释、缩进围栏、「无（原因）」、括号说明里的反引号
cp "$T/r/context.md" "$T/ctx.bak2"; h=$(git -C "$T/r" rev-parse HEAD)
ctx() { printf '# ctx\n## 跨 Phase 关键约定\n%s\n' "$1" > "$T/r/context.md"; }
ctx '<!-- 多行注释
说明 <!-- 嵌套 --> -->
- 契约路径：`api/`'
c comment_close_line_not_swallowing 0 '契约路径：1 条 glob' "$h"
ctx '<!-- a -->- 契约路径：`api/` `db/`<!-- `src/` -->'
c same_line_comments_nongreedy 0 '契约路径：2 条 glob' "$h"
ctx '- 例：
  ```
  - 契约路径：`src/`
  ```
- 契约路径：`api/`'
c indented_fence_ignored 0 '契约路径：1 条 glob' "$h"
ctx '- 契约路径：无（纯内部脚本，没有别人依赖）'
c none_with_reason 0 '契约路径：无' "$h"
ctx '- 契约路径：`api/`（不含 `internal/`）'
c backticks_in_note_not_globs 0 '契约路径：1 条 glob' "$h"
ctx '- 契约路径：`api/`、`db/`（见 `说明文档`）'
c cjk_backticks_in_note_not_unparseable 0 '契约路径：2 条 glob' "$h"
cp "$T/ctx.bak2" "$T/r/context.md"

# 中文文件名（git 默认把路径输出成带引号的八进制，path_match 恒不匹配、未跟踪文件 grep 不到）
ctx '- 契约路径：`docs/api/`'; g add context.md; g commit -qm ctxcjk
h=$(git -C "$T/r" rev-parse HEAD); mkdir -p "$T/r/docs/api"; echo '# 鉴权' > "$T/r/docs/api/鉴权.md"; g add -A; g commit -qm cjk
c cjk_contract_path 1 '契约面：docs/api/鉴权\.md（匹配 docs/api/）' "$h"
h=$(git -C "$T/r" rev-parse HEAD); echo 'TOKEN = 1' > "$T/r/新建.py"
c cjk_untracked_scanned 1 '新建\.py:1:' "$h"
rm "$T/r/新建.py"; echo 'import subprocess' > "$T/r/工具.py"; g add -A; g commit -qm cjk2
c cjk_committed_keyword 1 '工具\.py:1: subprocess' "$h"

# 命中标题分开报两类
ctx '- 契约路径：`api/`'; h=$(git -C "$T/r" rev-parse HEAD); mkdir -p "$T/r/api"; echo 'x = 1' > "$T/r/api/only.py"
c contract_only_heading 1 '命中：安全关键词 0 处、契约面 1 处' "$h"
echo 'import subprocess' > "$T/r/api/only.py"
c both_heading 1 '命中：安全关键词 1 处、契约面 1 处' "$h"
rm "$T/r/api/only.py"; echo 'import subprocess' > "$T/r/kw.py"
c keyword_only_heading 1 '命中：安全关键词 1 处、契约面 0 处' "$h"
rm "$T/r/kw.py"

# `**/` 匹配 0 层目录：`**/schema.proto` 命中根目录的 schema.proto，`api/**/v1.yaml` 命中 api/v1.yaml
ctx '- 契约路径：`**/schema.proto` `api/**/v1.yaml`'; g add context.md; g commit -qm ctxgs0; h=$(git -C "$T/r" rev-parse HEAD)
echo 'm' > "$T/r/schema.proto"; mkdir -p "$T/r/api"; echo 'v' > "$T/r/api/v1.yaml"
c globstar_zero_layer_root 1 '契约面：schema\.proto（匹配 \*\*/schema\.proto）' "$h"
c globstar_zero_layer_middle 1 '契约面：api/v1\.yaml（匹配 api/\*\*/v1\.yaml）' "$h"
rm -f "$T/r/schema.proto" "$T/r/api/v1.yaml"

# 解析不了就报 rc=2：无反引号 glob 后跟反引号说明、值以说明开头、反引号不成对
h=$(git -C "$T/r" rev-parse HEAD)
ctx '- 契约路径：api/ db/（不含 `internal/`）'
c glob_bare_then_backtick_note_unparseable 2 '契约路径.*解析不出' "$h"
ctx '- 契约路径：见 `docs/contract.md`'
c glob_note_first_unparseable 2 '契约路径.*解析不出' "$h"
ctx '- 契约路径：`api/` `db/'
c glob_unpaired_backtick_unparseable 2 '契约路径.*解析不出' "$h"
# 「无」的几种写法都算无；反引号里的中文路径是合法 glob
for v in '`无`' '无，纯内部脚本' '无；没有对外接口' '无——没有对外接口' '**无**'; do
  ctx "- 契约路径：$v"
  c "none_variant[$v]" 0 '契约路径：无' "$h"
done
ctx '- **契约路径：无**'
c none_inside_bold_label 0 '契约路径：无' "$h"
ctx '- 契约路径：`docs/鉴权.md`'; g add context.md; g commit -qm ctxcjkglob; h=$(git -C "$T/r" rev-parse HEAD)
echo 'more' >> "$T/r/docs/api/鉴权.md"; mkdir -p "$T/r/docs"; echo '# x' > "$T/r/docs/鉴权.md"
c cjk_glob_in_backticks 1 '契约面：docs/鉴权\.md（匹配 docs/鉴权\.md）' "$h"
rm -f "$T/r/docs/鉴权.md"; git -C "$T/r" checkout -q -- docs/api/鉴权.md

# diff 前缀固定：仓库配了 diff.noprefix / diff.mnemonicPrefix 时文件名照样认得
h=$(git -C "$T/r" rev-parse HEAD)
echo 'x = 1' > "$T/r/pfx.py"; g add pfx.py; g commit -qm pfx0; h=$(git -C "$T/r" rev-parse HEAD)
echo 'import subprocess' > "$T/r/pfx.py"   # 未提交：HEAD 对工作树的 diff 在 mnemonicPrefix 下是 c/ w/
git -C "$T/r" config diff.mnemonicPrefix true
c prefix_mnemonic_ok 1 '(^|\s)pfx\.py:1: subprocess' "$h"
git -C "$T/r" config --unset diff.mnemonicPrefix; git -C "$T/r" config diff.noprefix true
c prefix_noprefix_ok 1 '(^|\s)pfx\.py:1: subprocess' "$h"
git -C "$T/r" config --unset diff.noprefix; g commit -qam pfx1
# 子目录里跑：关键词命中的路径相对当前目录（与契约面一致）
mkdir -p "$T/r/sub2"; echo 'import subprocess' > "$T/r/sub2/k.py"; g add sub2/k.py; g commit -qm sub2
n=$((n+1)); out=$(cd "$T/r/sub2" && bash "$SCAN" "$h" 2>&1)
printf '%s' "$out" | grep -qE '(^|\s)k\.py:1: subprocess' || { fail=$((fail+1)); echo "FAIL keyword_path_relative_in_subdir"; printf '%s\n' "$out" | tail -3 | sed 's/^/    /'; }

if [ "$fail" -eq 0 ]; then echo "checked $n cases: all passed"; exit 0; fi
echo "checked $n cases: $fail failed"; exit 1
