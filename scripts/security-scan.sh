#!/usr/bin/env bash
# 双模型工作流 — 安全敏感 diff 预检（纯本地 grep，零 token 消耗）
#
# 用途: 全局者审查工作者输出前运行。不依赖工作者「关键决策点」自报，
#       对 diff 新增行做客观关键词扫描，命中即强制走 critic/security-reviewer 审查。
#       第二类命中「契约面」：context.md「## 跨 Phase 关键约定」里有 `契约路径：<glob 列表>` 时，
#       改动文件的路径（git diff --name-only：含删除、改名前后两个路径、未跟踪文件，不排除 .md）按 glob 独立判定，
#       触到即命中（纯删除导出函数这类没有新增行的改动也算）。glob 写法与 gate-diff.sh 的 `测试路径：` 相同：
#       以 / 结尾且中间没有 / 的匹配任意一级目录名；含 / 的按相对项目根的全路径匹配（结尾 / = 前缀；**/ 还可以匹配 0 层目录）；不含 / 的按文件名匹配；
#       有反引号时只取第一组连续的反引号 glob（之后的说明文字、括号里的反引号不当 glob）；值必须以反引号 glob 开头、反引号成对，否则 rc=2（解析不了就报）；
#       写「无」= 不查（`无`、无（原因）、无，…、无；…、无——… 都算）；HTML 注释、代码围栏（可缩进）里的不算。规则正文见模板 .workflow/outcome.md「契约路径」。
#
# 用法:
#   security-scan.sh            # 扫描未提交改动（相对 HEAD，含 staged + unstaged）
#   security-scan.sh <base>     # 额外扫描 <base>..HEAD 的已提交改动
#   只扫当前目录这棵子树（`-- .`）：项目可能是大仓库里的一个子目录，在项目根目录跑
#
# 原则：解析不了就报出来（rc=2），不静默当作没有。
# 不查（构造出来的对抗写法，不追）：context.md 里四个反引号的外围栏套三个反引号的示例、开围栏同一行带 <!-- 注释。
#
# 退出码: 0 = 未命中；1 = 命中（必须 invoke 安全审查子代理）；
#         2 = 没跑成：不在 git 工作树里（含 .git 目录内、裸仓库）、还没有提交、<base> 不是一个 commit（含空串）、参数多于 1 个、
#             `契约路径：` 行存在但解析不出 glob
#         （2 不是「未命中」。下面的 git diff 把报错丢进 /dev/null，所以这些前提必须先查，否则坏 ref 会静默变成 0）
#
# 注意: 只打印 file:line + 命中的关键词本身，永不输出整行内容（避免本脚本成为密钥泄露源）。
set -uo pipefail

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  echo "[security-scan] 当前目录不是 git 仓库" >&2
  exit 2
fi
if [ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" != true ]; then
  echo "[security-scan] 当前目录不在 git 工作树里（.git 目录内或裸仓库），diff 跑不了，预检没跑成" >&2
  exit 2
fi

if [ "$#" -gt 1 ]; then
  echo "[security-scan] 用法: security-scan.sh [<base>]（只收 1 个参数，收到 $# 个），预检没跑成" >&2
  exit 2
fi
BASE="${1:-}"
if ! git rev-parse --verify -q HEAD >/dev/null; then
  echo "[security-scan] 仓库还没有提交（HEAD 不存在），对 HEAD 的 diff 跑不了，预检没跑成" >&2
  exit 2
fi
if [ "$#" -eq 1 ] && ! git rev-parse --verify -q "$BASE^{commit}" >/dev/null; then  # 按参数个数判，空串也要报
  echo "[security-scan] <base>「$BASE」不是一个 commit，预检没跑成" >&2
  exit 2
fi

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

CGLOBS=$(read_globs "契约路径"); crc=$?
if [ "$crc" = 2 ]; then
  echo "[security-scan] context.md「跨 Phase 关键约定」里的「契约路径：」行解析不出 glob（写成反引号包住的 glob 列表，或写「无」），预检没跑成" >&2
  exit 2
fi
case "$crc" in
  0) if [ -n "$CGLOBS" ]; then C_DESC="$(printf '%s' "$CGLOBS" | grep -c .) 条 glob"; else C_DESC="无"; fi ;;
  *) C_DESC="context.md 里没有，未查"; CGLOBS="" ;;
esac

# 分类关键词（大小写不敏感，只扫代码/配置，排除 .md 文档）
# 认证/会话 | 密钥凭据 | 注入/命令执行 | 路径穿越/权限 | 外部请求
PATTERN='auth|login|jwt|cookie|passw(or)?d|secret|token|api[_-]?key|credential|private[_-]?key|\.env([^A-Za-z0-9_]|$)|select .+ from|insert into|delete from|drop table|exec\(|execute\(|eval\(|spawn|subprocess|os\.system|shell=true|child_process|\.\./|chmod|chown|sudo |http://|https://|fetch\(|requests\.(get|post|put|delete)|axios\.|curl |wget |ssh |scp |iptables'

EXCLUDES=(':(exclude)*.md' ':(exclude)context*.md' ':(exclude)WORKFLOW.md')

collect_diff() {
  # 前缀固定 a/ b/、不上色、不走外部 diff（不受 diff.noprefix、diff.mnemonicPrefix、color.diff=always 影响）；
  # --relative 与契约面一致：在子目录跑时路径相对项目根（当前目录）
  git -c core.quotePath=false diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ --relative -U0 HEAD -- . "${EXCLUDES[@]}" 2>/dev/null
  if [ -n "$BASE" ]; then
    git -c core.quotePath=false diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ --relative -U0 "$BASE"..HEAD -- . "${EXCLUDES[@]}" 2>/dev/null
  fi
}

export PATTERN
HITS=$(collect_diff | awk '
  BEGIN { IGNORECASE = 1; pat = ENVIRON["PATTERN"] }
  # diff 头只认 `diff --git` 之后、第一个 `@@` 之前的 `+++ b/…` / `+++ /dev/null`：内容行以 ++ 开头时既不能改写 file，也不能被跳过不扫
  /^diff --git / { hdr = 1; file = ""; next }
  hdr && /^\+\+\+ (b\/|\/dev\/null)/ { file = substr($0, 5); sub(/^b\//, "", file); next }
  /^@@ /     { hdr = 0; split($0, a, " "); split(a[3], b, ","); line = substr(b[1], 2) + 0; next }
  hdr { next }
  /^\+/ {
    if (match($0, pat)) {
      print file ":" line ": " substr($0, RSTART, RLENGTH)
    }
    line++
  }
')

# 未跟踪的新文件不在 git diff 里，单独扫描（工作者新建文件是常见场景）
# git 调用一律带 -c core.quotePath=false：否则中文路径输出成 "\351\211…" 带引号的八进制，path_match 恒不匹配、grep 找不到文件（路径里含制表符、换行、双引号、反斜杠时 git 仍加引号，这类路径不保证查到）
UNTRACKED_HITS=$(git -c core.quotePath=false ls-files --others --exclude-standard -- . ':(exclude)*.md' \
  | while IFS= read -r f; do
      [ -f "$f" ] || continue
      grep -inoE "$PATTERN" -- "$f" 2>/dev/null | head -20 | sed "s|^|$f:|"
    done)

if [ -n "$UNTRACKED_HITS" ]; then
  HITS="${HITS:+$HITS
}$UNTRACKED_HITS"
fi

# 契约面：改动文件的路径（含删除、改名前后、未跟踪；不排除 .md）
CONTRACT_HITS=""
if [ -n "$CGLOBS" ]; then
  CONTRACT_HITS=$( { git -c core.quotePath=false diff --relative --name-only --no-renames HEAD -- .
      [ -n "$BASE" ] && git -c core.quotePath=false diff --relative --name-only --no-renames "$BASE"..HEAD -- .
      git -c core.quotePath=false ls-files --others --exclude-standard -- .; } 2>/dev/null | sort -u | while IFS= read -r f; do
        [ -z "$f" ] && continue
        while IFS= read -r gl; do
          [ -n "$gl" ] && path_match "$f" "$gl" && { echo "契约面：$f（匹配 $gl）"; break; }
        done <<<"$CGLOBS"
      done)
fi
if [ -n "$CONTRACT_HITS" ]; then
  HITS="${HITS:+$HITS
}$CONTRACT_HITS"
fi

# 无条件印出扫了什么，未命中和命中都印：「未命中」只在这个范围内成立
SCOPE="子树 $(git rev-parse --show-prefix 2>/dev/null)"; [ "$SCOPE" = "子树 " ] && SCOPE="仓库根"
echo "[security-scan] 范围：${SCOPE}；未提交改动 + 未跟踪文件${BASE:+ + ${BASE}..HEAD 的已提交改动}；契约路径：${C_DESC}"
if [ -z "$HITS" ]; then
  echo "[security-scan] ✅ 未命中安全敏感关键词，可按常规流程审查"
  exit 0
fi

COUNT=$(printf '%s\n' "$HITS" | wc -l)
CC=0; [ -n "$CONTRACT_HITS" ] && CC=$(printf '%s\n' "$CONTRACT_HITS" | wc -l)
KC=$((COUNT - CC))
# 两类分开报：只有契约面命中时，标题不能说成「安全敏感改动」
echo "[security-scan] ⚠️  命中：安全关键词 $KC 处、契约面 $CC 处（file:line: 关键词 / 契约面：路径）:"
printf '%s\n' "$HITS" | sort -u | head -50
if [ "$COUNT" -gt 50 ]; then echo "  ...（仅显示前 50 处）"; fi
echo ""
echo "[security-scan] → 必须 invoke critic / security-reviewer 对相关文件做结构化审查，不得仅凭工作者摘要放行"
if [ -n "$CONTRACT_HITS" ]; then
  echo "[security-scan] → 契约面命中：critic 另审「契约兼容性」「不可逆性」；退用 security-reviewer 时写明缺这两维（见 .workflow/outcome.md「契约路径」）"
fi
exit 1
