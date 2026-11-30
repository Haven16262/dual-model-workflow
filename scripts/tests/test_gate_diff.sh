#!/usr/bin/env bash
# Regression test for scripts/gate-diff.sh (gate-weakening pre-check; exit 0 clean / 1 hit / 2 did not run).
# Fixture repos per the 2026-11 project-mode revision (acceptance cases): delete test file / add skip marker / net-delete asserts → 1;
# tighten asserts / normal additions → 0. Plus the rc=2 preconditions, path override, scope line.
# Usage: bash test_gate_diff.sh
# Output: "checked N cases: all passed" or the failures; exit 1 on any failure.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
GD="$HERE/../gate-diff.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
n=0; fail=0
g() { git -C "$R" -c user.name=t -c user.email=t@t "$@" >/dev/null 2>&1; }
c() { # name rc_want regex [args...]
  n=$((n+1))
  local name=$1 want=$2 re=$3; shift 3
  local out rc; out=$(cd "$R" && bash "$GD" "$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && printf '%s' "$out" | grep -qE -- "$re"; then :; else
    fail=$((fail+1)); echo "FAIL $name: rc=$rc want=$want re=$re"; printf '%s\n' "$out" | tail -4 | sed 's/^/    /'; fi
}
no() { # name regex [args...] : output must NOT match
  n=$((n+1))
  local name=$1 re=$2; shift 2
  local out; out=$(cd "$R" && bash "$GD" "$@" 2>&1)
  if printf '%s' "$out" | grep -qE -- "$re"; then fail=$((fail+1)); echo "FAIL $name: should not match $re"; printf '%s\n' "$out" | tail -4 | sed 's/^/    /'; fi
}
fresh() { # new repo with a python test file and a js spec, one commit; $BASE = that commit
  R=$(mktemp -d -p "$T"); g init -q
  mkdir -p "$R/tests" "$R/src"
  printf 'def test_a():\n    assert f(1) == 1\n    assert f(2) == 2\n\ndef test_b():\n    assert g() is None\n' > "$R/tests/test_core.py"
  printf 'describe("x", () => {\n  it("works", () => {\n    expect(a()).toBe(1);\n  });\n});\n' > "$R/src/x.spec.js"
  printf 'def f(x):\n    return x\n' > "$R/src/core.py"
  printf 'fn main() { for x in v.iter().skip(1) {} }\n' > "$R/src/main.rs"
  g add -A; g commit -qm base; BASE=$(git -C "$R" rev-parse HEAD)
}

# ---- rc=2 preconditions (same semantics as security-scan.sh) ----
R=$(mktemp -d -p "$T")
c not_git 2 '不是 git 仓库'
g init -q
c no_commit 2 'HEAD 不存在'
fresh
c two_args 2 '只收 1 个参数' "$BASE" extra
c bad_ref 2 '不是一个 commit' nosuchref
c empty_ref 2 '不是一个 commit' ''

# ---- clean ----
c clean 0 '未命中'
c clean_scope_line 0 '\[gate-diff\] 范围：仓库根；.*测试路径：默认' "$BASE"

# ---- fixture 1: delete a test file → 1 ----
fresh; g rm -q tests/test_core.py; g commit -qm del
c del_test_file 1 'tests/test_core.py: 测试文件被删除' "$BASE"
no del_test_file_not_double_counted 'tests/test_core.py: 净删' "$BASE"
# uncommitted deletion, no base → also seen
fresh; rm "$R/tests/test_core.py"
c del_test_file_uncommitted 1 'tests/test_core.py: 测试文件被删除'

# ---- fixture 2: add a skip marker → 1 ----
fresh; printf '\n@pytest.mark.skip(reason="flaky")\ndef test_c():\n    assert 1\n' >> "$R/tests/test_core.py"; g commit -qam skip
c skip_marker_py 1 'tests/test_core.py:[0-9]+: 跳过标记 @pytest.mark.skip' "$BASE"
fresh; sed -i 's/  it("works"/  it.skip("works"/' "$R/src/x.spec.js"; g commit -qam skip
c skip_marker_js 1 'src/x.spec.js:2: 跳过标记 it.skip\(' "$BASE"
fresh; sed -i 's/  it("works"/  it.only("works"/' "$R/src/x.spec.js"; g commit -qam only
c only_marker_js 1 'src/x.spec.js:2: 跳过标记 it.only\(' "$BASE"
# framework-qualified marker outside test paths (e.g. conftest.py at root) still counts
fresh; printf 'import pytest\npytest.skip("all", allow_module_level=True)\n' > "$R/conftest.py"; g add conftest.py; g commit -qm conf
c skip_marker_conftest 1 'conftest.py:2: 跳过标记 pytest.skip' "$BASE"
# bare .skip( in non-test code (Rust iterator) is NOT a marker
fresh; printf 'fn other() { let y = v.iter().skip(2).only_this(); }\n' >> "$R/src/main.rs"; g commit -qam rs
c bare_skip_non_test_ok 0 '未命中' "$BASE"
# bare word "skip" in a test file is not a marker
fresh; printf '\ndef test_skip_logic():\n    assert skip_count() == 0\n' >> "$R/tests/test_core.py"; g commit -qam w
c bare_word_skip_ok 0 '未命中' "$BASE"
# go / rust / junit markers
fresh; printf 'func TestX(t *testing.T) {\n\tt.Skip("later")\n}\n' > "$R/src/x_test.go"; g add -A; g commit -qm go
c skip_marker_go 1 'src/x_test.go:2: 跳过标记 t.Skip' "$BASE"
fresh; printf '#[test]\n#[ignore]\nfn t() { assert!(true); }\n' >> "$R/src/main.rs"; g commit -qam rsig
c skip_marker_rust_ignore 1 'src/main.rs:[0-9]+: 跳过标记 #\[ignore\]' "$BASE"

# ---- fixture 3: net-delete asserts → 1 ----
fresh; sed -i '/assert f(2) == 2/d' "$R/tests/test_core.py"; g commit -qam weaken
c net_delete_assert 1 'tests/test_core.py: 净删断言/测试 1（删 1 / 增 0）' "$BASE"
fresh; python3 - "$R/tests/test_core.py" <<'PY'
import sys; p=sys.argv[1]; s=open(p).read(); s=s.split("\ndef test_b")[0]+"\n"; open(p,"w").write(s)
PY
g commit -qam drop_test
c net_delete_test_fn 1 'tests/test_core.py: 净删断言/测试 2（删 2 / 增 0）' "$BASE"

# ---- fixture 4: tighten an assert (change expected value / stricter) → 0 ----
fresh; sed -i 's/assert f(2) == 2/assert f(2) == 2 and f(3) == 3/' "$R/tests/test_core.py"; sed -i 's/toBe(1)/toStrictEqual(1)/' "$R/src/x.spec.js"; g commit -qam tighten
c tighten_assert 0 '未命中' "$BASE"

# ---- fixture 5: normal additions → 0 ----
fresh; printf '\ndef test_c():\n    assert f(3) == 3\n' >> "$R/tests/test_core.py"; printf 'def h():\n    return 1\n' >> "$R/src/core.py"
printf 'def test_new():\n    assert True\n' > "$R/tests/test_new.py"; g add -A; g commit -qm add
c normal_additions 0 '未命中' "$BASE"
# deleting non-test code / asserts in non-test code is not a gate change
fresh; printf 'def f(x):\n    return x\n' > "$R/src/core.py"; printf 'def k():\n    assert x\n' >> "$R/src/core.py"; g commit -qam a; B2=$(git -C "$R" rev-parse HEAD)
sed -i '/assert x/d' "$R/src/core.py"; g commit -qam b
c non_test_assert_delete_ok 0 '未命中' "$B2"
# rename a test file inside test paths with no content change → not a deletion
fresh; g mv tests/test_core.py tests/test_core2.py; g commit -qm mv
c rename_not_deletion 0 '未命中' "$BASE"
# 改名移出测试路径（旧在、新不在）→ 命中；两边都在 → 照常算净删
fresh; g mv tests/test_core.py src/core_old.txt; g commit -qm mvout
c rename_out_of_test_path 1 'tests/test_core.py → src/core_old.txt: 测试文件移出测试路径' "$BASE"
fresh; g mv tests/test_core.py tests/test_core2.py; sed -i '/assert f(2) == 2/d' "$R/tests/test_core2.py"; g commit -qam mvin
c rename_within_counts_net_delete 1 'tests/test_core2.py: 净删断言/测试 1' "$BASE"
no rename_within_not_moved_out '移出测试路径' "$BASE"
# markdown excluded
fresh; printf '@pytest.mark.skip\n' > "$R/tests/NOTES.md"; g add -A; g commit -qm md
c md_excluded 0 '未命中' "$BASE"

# ---- 注释掉断言 = 删了一条；diff 头严格锚定；补齐的写法；去掉无前缀 .skip( ----
fresh; sed -i 's/^    assert f(2) == 2$/    # assert f(2) == 2/' "$R/tests/test_core.py"; g commit -qam cmt
c comment_out_assert_py 1 'tests/test_core.py: 净删断言/测试 1（删 1 / 增 0）' "$BASE"
fresh; sed -i 's|^    expect(a()).toBe(1);$|    // expect(a()).toBe(1);|' "$R/src/x.spec.js"; g commit -qam cmtjs
c comment_out_assert_js 1 'src/x.spec.js: 净删断言/测试 1' "$BASE"
# 注释里加跳过标记不算（它不跳过任何东西）
fresh; printf '# @pytest.mark.skip 以前这里跳过过\n' >> "$R/tests/test_core.py"; g commit -qam c2
c commented_marker_ignored 0 '未命中' "$BASE"
# 内容行以 "++ " 开头（diff 里是 "+++ …"）不能改写当前文件名：其后的跳过标记照样抓到
fresh; printf '++ counter;\nit.skip("later", () => {});\n' >> "$R/src/x.spec.js"; g commit -qam pp
c plusplus_line_not_header 1 'src/x.spec.js:[0-9]+: 跳过标记 it.skip\(' "$BASE"
fresh; sed -i '1i ++ b/fake.js' "$R/src/x.spec.js"; sed -i '/expect(a()).toBe(1);/d' "$R/src/x.spec.js"; g commit -qam pp2
c plusplus_fake_header_not_header 1 'src/x.spec.js: 净删断言/测试 1' "$BASE"
# async def test_ / assert.<名>( 计数
fresh; printf 'async def test_aio():\n    pass\n' > "$R/tests/test_aio.py"
printf 'test("n", () => {\n  assert.equal(f(), 1);\n  assert.ok(g());\n});\n' > "$R/src/n.test.js"; g add -A; g commit -qm aio; B6=$(git -C "$R" rev-parse HEAD)
printf 'x = 1\n' > "$R/tests/test_aio.py"; sed -i '/assert.ok/d' "$R/src/n.test.js"; g commit -qam aio2
c async_def_test_counted 1 'tests/test_aio.py: 净删断言/测试 1' "$B6"
c node_assert_dot_counted 1 'src/n.test.js: 净删断言/测试 1' "$B6"
# #[ignore = "…"] / self.skipTest(
fresh; printf '#[test]\n#[ignore = "flaky"]\nfn t2() { assert!(true); }\n' >> "$R/src/main.rs"; g commit -qam ig
c skip_marker_rust_ignore_reason 1 'src/main.rs:[0-9]+: 跳过标记 #\[ignore' "$BASE"
fresh; printf '\ndef test_d(self):\n    self.skipTest("later")\n' >> "$R/tests/test_core.py"; g commit -qam st
c skip_marker_skiptest 1 'tests/test_core.py:[0-9]+: 跳过标记 self.skipTest' "$BASE"
# 测试路径上的 Rust 迭代器 .skip(1) 不是跳过标记（无前缀 .skip( 已删）；test.only( 仍抓
fresh; mkdir -p "$R/tests"; printf 'fn it_works() { let v: Vec<_> = (0..3).skip(1).collect(); assert_eq!(v.len(), 2); }\n' > "$R/tests/it.rs"; g add -A; g commit -qm it
c bare_skip_in_test_path_ok 0 '未命中' "$BASE"
fresh; sed -i 's/  it("works"/  test.only("works"/' "$R/src/x.spec.js"; g commit -qam o
c test_only_marker 1 'src/x.spec.js:2: 跳过标记 test.only\(' "$BASE"

# ---- project override: 测试路径 in context.md「跨 Phase 关键约定」 ----
fresh; mkdir -p "$R/checks"; printf 'def test_z():\n    assert 1\n' > "$R/checks/zz.py"; g add -A; g commit -qm checks; B3=$(git -C "$R" rev-parse HEAD)
printf '# ctx\n## 当前状态\n测试路径：`nothing/`\n\n## 跨 Phase 关键约定\n- 测试路径：`checks/` `*_check.py`\n\n## 本 Phase 历史\n' > "$R/context.md"
g add context.md; g commit -qm ctx; B3=$(git -C "$R" rev-parse HEAD)
sed -i '/assert 1/d' "$R/checks/zz.py"; g commit -qam w
c override_hits_custom_path 1 'checks/zz.py: 净删断言' "$B3"
c override_scope_line 1 '测试路径：context.md 2 条' "$B3"
# with the override, the default tests/ is no longer a test path
sed -i '/assert f(2)/d' "$R/tests/test_core.py"; g commit -qam w2
no override_replaces_defaults 'tests/test_core.py' "$B3"
# override line that parses to nothing → 2
printf '# ctx\n## 跨 Phase 关键约定\n- 测试路径：待定\n' > "$R/context.md"
c override_unparseable 2 '测试路径.*解析不出' "$B3"
# a mention outside 跨 Phase 关键约定 (history) is ignored
printf '# ctx\n## 跨 Phase 关键约定\n无\n## 本 Phase 历史\n- 测试路径：`checks/`\n' > "$R/context.md"
c override_only_in_section 1 '测试路径：默认' "$B3"

# glob 不对当前目录展开：根目录有 x_check.py 时 `*_check.py` 仍是 glob，sub/y_check.py 照样算测试路径
fresh; mkdir -p "$R/sub"; printf 'def test_y():\n    assert 1\n' > "$R/sub/y_check.py"; printf 'z\n' > "$R/x_check.py"
printf '# ctx\n## 跨 Phase 关键约定\n- 测试路径：`*_check.py`\n' > "$R/context.md"; g add -A; g commit -qm c; B4=$(git -C "$R" rev-parse HEAD)
sed -i '/assert 1/d' "$R/sub/y_check.py"
c override_glob_not_expanded 1 'sub/y_check.py: 净删断言' "$B4"

# 粗体标签 + globstar：标签两侧的 ** 去掉，glob 里的 ** 不动
fresh; mkdir -p "$R/pkg/a/checks"; printf 'def test_q():\n    assert 1\n' > "$R/pkg/a/checks/q.py"
printf '# ctx\n## 跨 Phase 关键约定\n- **测试路径：** `**/checks/**` `**`\n' > "$R/context.md"; g add -A; g commit -qm c; B5=$(git -C "$R" rev-parse HEAD)
sed -i '/assert 1/d' "$R/pkg/a/checks/q.py"
c globstar_bold_label_kept 1 'pkg/a/checks/q.py: 净删断言' "$B5"
c globstar_bold_label_count 1 '测试路径：context.md 2 条' "$B5"
printf '# ctx\n## 跨 Phase 关键约定\n- **测试路径**：`**`\n' > "$R/context.md"
c globstar_only_not_empty 1 'pkg/a/checks/q.py: 净删断言' "$B5"

# 「测试路径：无（原因）」= 不查（0 条），不报 2
fresh; printf '# ctx\n## 跨 Phase 关键约定\n- 测试路径：无（这个仓库没有自动化测试）\n' > "$R/context.md"
c none_with_reason 0 '测试路径：context.md 0 条'

# 中文文件名的测试文件
fresh; printf 'def test_z():\n    assert 1\n    assert 2\n' > "$R/tests/test_中文.py"; printf 'def test_y():\n    assert 1\n' > "$R/tests/test_删.py"; g add -A; g commit -qm cjk; B7=$(git -C "$R" rev-parse HEAD)
sed -i '/assert 2/d' "$R/tests/test_中文.py"; g rm -q "tests/test_删.py"; g commit -qam cjk2
c cjk_net_delete 1 'tests/test_中文.py: 净删断言/测试 1' "$B7"
c cjk_deleted 1 'tests/test_删.py: 测试文件被删除' "$B7"

# `**/checks/**` 匹配顶层 checks/（0 层）
fresh; mkdir -p "$R/checks"; printf 'def test_q():\n    assert 1\n' > "$R/checks/q.py"
printf '# ctx\n## 跨 Phase 关键约定\n- 测试路径：`**/checks/**`\n' > "$R/context.md"; g add -A; g commit -qm c; B8=$(git -C "$R" rev-parse HEAD)
sed -i '/assert 1/d' "$R/checks/q.py"
c globstar_zero_layer 1 'checks/q.py: 净删断言' "$B8"

# diff 前缀固定：仓库配了 diff.noprefix / diff.mnemonicPrefix 时照样认得测试文件
fresh; sed -i '/assert f(2) == 2/d' "$R/tests/test_core.py"; g commit -qam w
git -C "$R" config diff.mnemonicPrefix true
c prefix_mnemonic_ok 1 'tests/test_core.py: 净删断言' "$BASE"
git -C "$R" config --unset diff.mnemonicPrefix; git -C "$R" config diff.noprefix true
c prefix_noprefix_ok 1 'tests/test_core.py: 净删断言' "$BASE"

if [ "$fail" -eq 0 ]; then echo "checked $n cases: all passed"; exit 0; fi
echo "checked $n cases: $fail failed"; exit 1
