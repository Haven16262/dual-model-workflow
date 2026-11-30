#!/usr/bin/env bash
# 双模型工作流 — 闸门削弱预检（纯本地 git diff 扫描，零 token 消耗）
#
# 用途: 全局者审查交接前与 security-scan.sh 同一个 base 一起运行。不依赖工作者自报，
#       查 diff 里有没有把测试（闸门）删掉、跳过、或净删断言。命中 ≠ 削弱，只是全局者要读命中块。
#       规则正文见模板 .workflow/outcome.md「闸门削弱预检」。
#
# 用法:
#   gate-diff.sh            # 扫描未提交改动（工作树 vs HEAD）
#   gate-diff.sh <base>     # 扫描 <base> 到工作树的全部改动（已提交 + 未提交）
#   只扫当前目录这棵子树（`-- .`），在项目根目录跑；项目覆盖测试路径读 ./context.md
#
# 查三类（都只看 diff，不跑测试）:
#   1. 测试路径上的文件被删除，或改名移出测试路径（旧路径在、新路径不在）；改名后仍在测试路径上的不算删除，照常算净删
#   2. 测试路径上的文件「净删」断言 / 测试函数定义：删除行里的计数 > 新增行里的计数（按文件算，改一行断言不算；
#      注释行（# // /* * 开头，#[ 除外）两边都不计数，所以把断言注释掉 = 删了一条）
#   3. 新增行里出现框架语法的跳过标记（注释行不算；不匹配裸词 skip），两档（outcome.md「闸门削弱预检」逐字同此，test_labels.sh 断言）：
#      第一档（任何文件）：`pytest.skip`、`@pytest.mark.skip`、`@pytest.mark.skipif`、`pytest.xfail`、`@pytest.mark.xfail`、`unittest.skip`、`self.skipTest(`、`t.Skip(`、`#[ignore`（含 `#[ignore = "…"]`）、`@Ignore`、`@Disabled`
#      第二档（只在测试路径上）：`it.skip(`、`test.skip(`、`describe.skip(`、`context.skip(`、`.only(` 同前四个前缀、`xit(`、`xdescribe(`、`xtest(`
#      不带前缀的 `.skip(` / `.only(` 不算（Rust、Java 流的 `.skip(n)` 很常见，测试文件里也有）
# diff 头只认 `diff --git` 之后、第一个 `@@` 之前的 `--- a/…`、`--- /dev/null`、`+++ b/…`、`+++ /dev/null`（内容行以 ++ 开头不会被当成文件名）
# 测试路径默认: test*/ tests/ __tests__/ test_* *_test.* *.test.* *.spec.*
#   项目可在 context.md「## 跨 Phase 关键约定」里写一行 `测试路径：<glob 列表>` 整体替换默认值（写法同 security-scan.sh 的 `契约路径：`）。
#   glob 规则：以 / 结尾且中间没有 / 的（如 tests/）匹配任意一级目录名；含 / 的按相对项目根的全路径匹配（结尾 / = 前缀）；
#   不含 / 的按文件名匹配。* 可以跨 /，**/ 还可以匹配 0 层目录（**/x 含根目录的 x，a/**/b 含 a/b）。有反引号时只取第一组连续的反引号 glob（之后的说明文字、括号里的反引号不当 glob）；
#   有反引号时值必须以反引号 glob 开头、反引号成对，否则 rc=2（解析不了就报）；反引号里可以写中文路径。
#   写「无」= 不查（`无`、无（原因）、无，…、无；…、无——… 都算）。HTML 注释、代码围栏（可缩进）里的不算。
#
# 原则：解析不了就报出来（rc=2），不静默当作没有。
# 不查（构造出来的对抗写法，不追）：非 Rust 文件里以 #[ 开头的「注释」（如 #[TODO] assert …，当成代码计数）、
#   不带行首 * 的跨行 /* */ 块注释里的断言（中间行照常计数）、context.md 里四个反引号的外围栏套三个反引号的示例、
#   开围栏同一行带 <!-- 注释。
#
# 退出码: 0 = 未命中；1 = 命中（全局者读命中块，判断是不是削弱）；
#         2 = 没跑成：不在 git 工作树里、还没有提交、<base> 不是一个 commit（含空串）、参数多于 1 个、
#             `测试路径：` 行存在但解析不出 glob（2 不是「未命中」）
set -uo pipefail

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  echo "[gate-diff] 当前目录不是 git 仓库" >&2
  exit 2
fi
if [ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" != true ]; then
  echo "[gate-diff] 当前目录不在 git 工作树里（.git 目录内或裸仓库），diff 跑不了，预检没跑成" >&2
  exit 2
fi
if [ "$#" -gt 1 ]; then
  echo "[gate-diff] 用法: gate-diff.sh [<base>]（只收 1 个参数，收到 $# 个），预检没跑成" >&2
  exit 2
fi
BASE="${1:-}"
if ! git rev-parse --verify -q HEAD >/dev/null; then
  echo "[gate-diff] 仓库还没有提交（HEAD 不存在），diff 跑不了，预检没跑成" >&2
  exit 2
fi
if [ "$#" -eq 1 ] && ! git rev-parse --verify -q "$BASE^{commit}" >/dev/null; then
  echo "[gate-diff] <base>「$BASE」不是一个 commit，预检没跑成" >&2
  exit 2
fi
REF="${BASE:-HEAD}"

# ---- 读 context.md「## 跨 Phase 关键约定」里的 `<标签>：` 行 → 每行一个 glob ----
# 返回 0 = 有这一行且解析出 glob（或写「无」）；1 = 没有这一行；2 = 有这一行但解析不出
read_globs() { # label
  [ -f context.md ] || return 1
  local raw
  raw=$(awk -v lab="$1" '
    BEGIN { re = "^[ \t]*([-*+][ \t]+)?(\\*\\*)?[ \t]*" lab "(\\*\\*)?[ \t]*(:|：)[ \t]*(\\*\\*)?" }  # 只去标签两侧的 **，glob 里的 ** 不动
    # 去 HTML 注释：逐段找 <!-- 与 -->（非贪婪，跨行的注释在闭合 --> 处结束，闭合行 --> 之后的正文保留）
    function strip(s,   out, p) {
      out = ""
      while (s != "") {
        if (incom) { p = index(s, "-->"); if (!p) return out; s = substr(s, p + 3); incom = 0 }
        else { p = index(s, "<!--"); if (!p) return out s; out = out substr(s, 1, p - 1); s = substr(s, p + 4); incom = 1 }
      }
      return out
    }
    fence { if ($0 ~ "^[ \t]*" fence) fence = ""; next }       # 围栏可缩进（列表里的围栏）
    { t = strip($0) }
    t ~ /^[ \t]*(```|~~~)/ { fence = substr(t, match(t, /(```|~~~)/), 3); next }
    t ~ /^## / { sec = (t ~ /^## 跨 Phase 关键约定/); next }
    sec && t ~ re { sub(re, "", t); print t; found = 1 }
    END { if (!found) exit 1 }
  ' context.md) || return 1
  local out="" bad=0 none=0 tok l bt
  while IFS= read -r l; do
    l=$(printf '%s' "$l" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    # 「无」= 不查：无、`无`、**无**、无（原因）、无，…、无；…、无——…
    if printf '%s' "$l" | grep -qE '^(\*\*)?`?无`?(\*\*)?([[:space:]]|（|\(|。|，|,|；|;|—|-|$)'; then none=1; continue; fi
    bt=0
    if printf '%s' "$l" | grep -q '`'; then
      bt=1
      # 解析不了就报（rc=2），不静默取一部分：反引号不成对，或值不是以反引号 glob 开头（`api/ db/（不含 \`x\`）`、`见 \`a.md\``）
      if [ $(( $(printf '%s' "$l" | tr -cd '`' | wc -c) % 2 )) = 1 ] || [ "${l#\`}" = "$l" ]; then bad=1; continue; fi
      # 只取第一组连续的反引号 glob（中间只隔空白或 , ， 、 ； ;），之后的说明文字（含括号里的反引号）不当 glob
      l=$(printf '%s' "$l" | awk '{ s = $0; out = ""
        while (substr(s, 1, 1) == "`") { s = substr(s, 2); j = index(s, "`"); if (!j) break
          out = out " " substr(s, 1, j - 1); s = substr(s, j + 1); sub(/^([ \t,;]|，|、|；)*/, "", s) }
        print out }')
    else
      l=$(printf '%s' "$l" | sed 's/[,，、；;]/ /g')
    fi
    set -f   # glob 不能对当前目录展开（`*.proto` 会变成目录里的真实文件名）
    for tok in $l; do
      # 反引号里的 glob 允许中文路径，只拒 ASCII 里不会出现在 glob 里的符号；没有反引号的只认 ASCII glob 字符（中文当说明文字 → 解析不出）
      if { [ "$bt" = 1 ] && ! printf '%s' "$tok" | grep -q '["'"'"'<>|;,()=:]'; } || \
         printf '%s' "$tok" | grep -qE '^[A-Za-z0-9_./*?{}!\[-]+$|^[A-Za-z0-9_./*?{}!\[-]*\][A-Za-z0-9_./*?{}!\[-]*$'; then
        out="${out}${tok}
"
      else
        bad=1
      fi
    done
    set +f
  done <<<"$raw"
  if [ "$bad" = 1 ] || { [ -z "$out" ] && [ "$none" = 0 ]; }; then
    return 2
  fi
  printf '%s' "$out"
  return 0
}

glob_eq() { # path pattern → 0 匹配。[[ == ]] 里 * 可以跨 /；`**/` 另可匹配 0 层目录：逐个试「去掉某个 **/」
  local p=$1 g=$2 rest=$2 pre="" a b
  [[ $p == $g ]] && return 0
  while [[ $rest == *'**/'* ]]; do
    a=${rest%%'**/'*}; b=${rest#*'**/'}
    glob_eq "$p" "$pre$a$b" && return 0
    pre="$pre$a**/"; rest=$b
  done
  return 1
}

path_match() { # path glob → 0 匹配
  local p=$1 gl=$2 core comp
  set -f
  if [ "${gl%/}" != "$gl" ]; then
    core=${gl%/}
    if [ "${core#*/}" != "$core" ]; then
      glob_eq "$p" "$core/*"; local r=$?; set +f; return $r
    fi
    local dir=${p%/*}
    [ "$dir" = "$p" ] && { set +f; return 1; }
    local IFS=/
    for comp in $dir; do
      if [[ $comp == $core ]]; then set +f; return 0; fi
    done
    set +f; return 1
  fi
  if [ "${gl#*/}" != "$gl" ]; then
    glob_eq "$p" "$gl"; local r=$?; set +f; return $r
  fi
  [[ ${p##*/} == $gl ]]; local r=$?; set +f; return $r
}

GLOBS=$(read_globs "测试路径"); grc=$?
if [ "$grc" = 2 ]; then
  echo "[gate-diff] context.md「跨 Phase 关键约定」里的「测试路径：」行解析不出 glob（写成反引号包住的 glob 列表，或写「无」），预检没跑成" >&2
  exit 2
fi
if [ "$grc" = 0 ]; then
  TP_DESC="context.md $(printf '%s' "$GLOBS" | grep -c .) 条"
else
  GLOBS=$(printf '%s\n' 'test*/' 'tests/' '__tests__/' 'test_*' '*_test.*' '*.test.*' '*.spec.*')
  TP_DESC="默认"
fi
is_test() { local gl; while IFS= read -r gl; do [ -n "$gl" ] && path_match "$1" "$gl" && return 0; done <<<"$GLOBS"; return 1; }

EXCL=(':(exclude)*.md')
# 下面的 -U0 diff 固定 --src-prefix=a/ --dst-prefix=b/ --no-color --no-ext-diff：不受 diff.noprefix、diff.mnemonicPrefix、color.diff=always 影响
# git 调用一律带 -c core.quotePath=false：否则中文路径输出成 "\351\211…" 带引号的八进制，path_match 恒不匹配（路径里含制表符、换行、双引号、反斜杠时 git 仍加引号，这类路径不保证查到）
# 改动过的文件（相对当前目录；改名按改名处理，不拆成删 + 增）
TESTFILES=""
DELETED=""
MOVED=""
while IFS=$'\t' read -r st a b; do
  [ -z "$st" ] && continue
  case "$st" in
    D*) is_test "$a" && DELETED="${DELETED}${a}
" ;;
    R*) if is_test "$b"; then TESTFILES="${TESTFILES}${b}
"   # 两边都在测试路径（或移进测试路径）：照常按新路径算净删
        elif is_test "$a"; then MOVED="${MOVED}${a} → ${b}
"   # 移出测试路径：测试从测试集里消失，等同删除
        fi ;;
    *)  is_test "$a" && TESTFILES="${TESTFILES}${a}
" ;;
  esac
done < <(git -c core.quotePath=false diff -M --relative --name-status "$REF" -- . "${EXCL[@]}" 2>/dev/null)

export TESTFILES DELETED MOVED
HITS=$(git -c core.quotePath=false diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ -M -U0 --relative "$REF" -- . "${EXCL[@]}" 2>/dev/null | awk '
  BEGIN {
    n = split(ENVIRON["TESTFILES"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") istest[a[i]] = 1
    n = split(ENVIRON["DELETED"], a, "\n");   for (i = 1; i <= n; i++) if (a[i] != "") isdel[a[i]] = 1
    # 断言 / 测试函数定义（每行至多算 1）
    asrt = "(^|[^A-Za-z0-9_])(assert|assert[A-Z_][A-Za-z_]*|assert\\.[A-Za-z_]+|self\\.assert[A-Za-z_]*|expect|require\\.[A-Za-z]+|t\\.(Error|Errorf|Fatal|Fatalf|Fail))[ \t]*[(!]|(^|[^A-Za-z0-9_])assert[ \t]|^[ \t]*(async[ \t]+)?def[ \t]+test[A-Za-z0-9_]*[ \t]*\\(|(^|[^A-Za-z0-9_.])(it|test|describe)[ \t]*\\(|func[ \t]+Test[A-Za-z0-9_]*[ \t]*\\(|#\\[test\\]|@Test([^A-Za-z]|$)|\\.should[^A-Za-z]"
    fw   = "@pytest\\.mark\\.skip(if)?|pytest\\.skip|@pytest\\.mark\\.xfail|pytest\\.xfail|unittest\\.skip|@unittest\\.skip|(^|[^A-Za-z0-9_])t\\.Skip(f|Now)?[ \t]*\\(|#\\[ignore([^A-Za-z0-9_]|$)|@Ignore([^A-Za-z]|$)|@Disabled([^A-Za-z]|$)|self\\.skipTest[ \t]*\\("
    tsk  = "(^|[^A-Za-z0-9_])(it|test|describe|context)\\.(skip|only)[ \t]*\\(|(^|[^A-Za-z0-9_])(xit|xdescribe|xtest)[ \t]*\\("
    cmt  = "^[ \t]*(#([^[]|$)|//|/\\*|\\*)"   # 注释行（#[ 是 Rust 属性，不算注释）
  }
  /^diff --git / { hdr = 1; file = ""; old = ""; next }
  hdr && /^--- (a\/|\/dev\/null)/ { old = substr($0, 5); sub(/^a\//, "", old); next }
  hdr && /^\+\+\+ (b\/|\/dev\/null)/ { file = substr($0, 5); sub(/^b\//, "", file); if (file == "/dev/null") file = old; next }
  /^@@ / { hdr = 0; split($0, x, " "); split(x[3], y, ","); line = substr(y[1], 2) + 0; next }
  hdr { next }
  /^-/ { l = substr($0, 2); if (l ~ cmt) next; if ((file in istest) && !(file in isdel) && l ~ asrt) del[file]++; seen[file] = 1; next }
  /^\+/ {
    l = substr($0, 2)
    if (l ~ cmt) { line++; next }
    if ((file in istest) && l ~ asrt) add[file]++
    seen[file] = 1
    if (match(l, fw)) { m = substr(l, RSTART, RLENGTH); sub(/^[^@#a-z]/, "", m); sub(/[^A-Za-z\]]+$/, "", m); print file ":" line ": 跳过标记 " m }
    else if ((file in istest) && match(l, tsk)) { m = substr(l, RSTART, RLENGTH); sub(/^[^a-z]/, "", m); sub(/[ \t]*\($/, "(", m); print file ":" line ": 跳过标记 " m }
    line++
    next
  }
  END {
    for (f in isdel) print f ": 测试文件被删除"
    n = split(ENVIRON["MOVED"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") print a[i] ": 测试文件移出测试路径"
    for (f in seen) if ((del[f] + 0) > (add[f] + 0)) print f ": 净删断言/测试 " (del[f] - add[f]) "（删 " (del[f] + 0) " / 增 " (add[f] + 0) "）"
  }
')

SCOPE="子树 $(git rev-parse --show-prefix 2>/dev/null)"; [ "$SCOPE" = "子树 " ] && SCOPE="仓库根"
echo "[gate-diff] 范围：${SCOPE}；${BASE:+${BASE}..}工作树（已提交 + 未提交，不含未跟踪文件）；测试路径：${TP_DESC}"
if [ -z "$HITS" ]; then
  echo "[gate-diff] ✅ 未命中：没有删测试文件、没有新增跳过标记、测试路径上没有净删断言"
  exit 0
fi
COUNT=$(printf '%s\n' "$HITS" | wc -l)
echo "[gate-diff] ⚠️  命中 $COUNT 处（file[:line]: 类别）:"
printf '%s\n' "$HITS" | sort -u | head -50
if [ "$COUNT" -gt 50 ]; then echo "  ...（仅显示前 50 处）"; fi
echo ""
echo "[gate-diff] → 全局者只读命中块，判断是不是削弱闸门（规则见 .workflow/outcome.md「闸门削弱预检」）"
exit 1
