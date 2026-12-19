#!/usr/bin/env bash
# Unit tests for k10-watch.py / k10-stop-gate.py / k10-subagent-report.py.
# A stub `claude` (K10_CLAUDE) records argv/cwd/stdin; no model is called.
# Output: "checked N cases: all passed" or failures; exit 1 on failure.
set -u
S=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; fail=0; OUT=""; RC=0
expect() { # name condition (eval'd)
  local name=$1; shift
  n=$((n+1))
  if ! eval "$@"; then fail=$((fail+1)); echo "FAIL $name"; printf '%s\n' "$OUT" | tail -6 | sed 's/^/    /'; fi
}
cat > "$T/claude" <<'STUB'
#!/bin/sh
d="${K10_STUB_LOG:?}"; i=$(ls "$d" | wc -l)
{ echo "ARGS: $*"; echo "CWD: $(pwd)"; echo "---"; cat; } > "$d/call-$i.txt"
case "$*" in *SendMessage*) echo "SENT" ;; *) [ -n "${K10_STUB_SLEEP:-}" ] && sleep "$K10_STUB_SLEEP"; [ -n "${K10_STUB_FAIL:-}" ] && { echo boom >&2; exit 3; }; printf 'S1 测试意见\nS2 另一条\n' ;; esac
STUB
chmod +x "$T/claude"
mkproj() { # dir mode
  local d="$1"; mkdir -p "$d/.workflow/templates" "$d/rules"
  printf '# ctx\n%s\n' "${2:+workflow-mode: $2}" > "$d/context.md"
  echo "SKEPTIC TEMPLATE" > "$d/.workflow/templates/skeptic.md"
  echo "PROPOSER TEMPLATE" > "$d/.workflow/templates/proposer.md"
  echo "rule text" > "$d/rules/r.md"
}
cfg() { printf '%s\n' "$2" > "$1/.workflow/k10.json"; }
run_watch() { # proj today logtag [env...]
  local p=$1 d=$2 tag=$3; shift 3
  mkdir -p "$T/log-$tag"
  OUT=$(env K10_STUB_LOG="$T/log-$tag" K10_CLAUDE="$T/claude" K10_TODAY="$d" "$@" python3 "$S/k10-watch.py" "$p" 2>&1); RC=$?
}
ROLES='"roles":{"skeptic":{"template":".workflow/templates/skeptic.md"},"proposer":{"template":".workflow/templates/proposer.md","isolated":true,"inputs":["rules/r.md"]}}'

# 1 no k10.json -> exit 2, says why
P=$T/p1; mkproj "$P" competition
run_watch "$P" 2026-10-01 a
expect nocfg '[ $RC = 2 ] && grep -q "缺 .workflow/k10.json" <<<"$OUT"'
# 2 invalid mode -> exit 2
P=$T/p2; mkproj "$P" 比赛; echo '{}' > "$P/.workflow/k10.json"
run_watch "$P" 2026-10-01 b
expect badmode '[ $RC = 2 ] && grep -q "模式行非法" <<<"$OUT"'
# 3 calendar: not due / due fires once with report + doorbell / not again
P=$T/p3; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","calendar":[{"id":"c1","date":"2026-10-02","roles":["skeptic"]}],'"$ROLES"'}'
run_watch "$P" 2026-10-01 c
expect cal_notdue '[ $RC = 0 ] && grep -q "查了 1 个触发条件.*触发 0 个" <<<"$OUT" && [ -z "$(ls "$T/log-c")" ]'
run_watch "$P" 2026-10-02 d
expect cal_due '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT" && ls "$P"/.workflow/reports/*-skeptic-c1.md >/dev/null 2>&1 && grep -q "门铃：已送达" <<<"$OUT"'
expect cal_args 'grep -q -- "--model opus --effort high --permission-mode default --allowedTools Read,Grep,Glob,WebSearch,WebFetch" "$T/log-d/call-0.txt" && grep -q "CWD: $P" "$T/log-d/call-0.txt"'
expect cal_template 'grep -q "SKEPTIC TEMPLATE" "$T/log-d/call-0.txt" && grep -q "日历召唤 c1" "$T/log-d/call-0.txt"'
expect cal_report_body 'grep -q "S1 测试意见" "$P"/.workflow/reports/*-skeptic-c1.md'
expect doorbell_tools 'grep -q -- "--allowedTools ListAgents,SendMessage" "$T/log-d/call-1.txt" && grep -q "x-overseer-" "$T/log-d/call-1.txt"'
run_watch "$P" 2026-10-03 e
expect cal_once '[ $RC = 0 ] && grep -q "触发 0 个" <<<"$OUT"'
# 4 k9 stall (rate rule with leaderboard): too few packs / fires / waits for N new packs
P=$T/p4; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":3,"slots_per_day":3,"end_date":"2026-10-03","target_rank":2,"roles":["skeptic"]},'"$ROLES"'}'
printf 'rank\tteam\tscore\tsubmissions\tbest_date\n1\ta\t900\t20\tx\n2\tb\t890\t10\tx\n3\tc\t800\t1\tx\n' > "$P/.workflow/leaderboard.tsv"
printf 'date\tpkg\tscore\nd\tp\t800\nd\tp\t800\nd\tp\t800\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 f
expect stall_too_few '[ $RC = 0 ] && grep -q "触发 0 个" <<<"$OUT"'
printf 'd\tp\t801\nd\tp\t800\nd\tp\t801\n' >> "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 g
expect stall_fire '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT" && ls "$P"/.workflow/reports/*-skeptic-stall-6.md >/dev/null 2>&1'
run_watch "$P" 2026-10-01 h
expect stall_wait_N '[ $RC = 0 ] && grep -q "触发 0 个" <<<"$OUT"'
# 4b stall uses mean of raw scores: a noise-driven +4 on the best (old rule would project 8 > gap 5 and stay silent) still fires
P=$T/p4b; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":3,"slots_per_day":3,"end_date":"2026-10-03","target_rank":2,"roles":["skeptic"]},'"$ROLES"'}'
printf 'rank\tteam\tscore\tsubmissions\tbest_date\n1\ta\t900\t20\tx\n2\tb\t809\t10\tx\n3\tc\t800\t1\tx\n' > "$P/.workflow/leaderboard.tsv"
printf 'date\tpkg\tscore\nd\tp\t800\nd\tp\t800\nd\tp\t800\nd\tp\t804\nd\tp\t799\nd\tp\t799\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 f2
expect stall_noise_fires '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT" && grep -rq "均值增量" "$P/.workflow/reports/"'
# 4c stall edge cases: first judgement needs 2N packs (5 packs, N=3 -> unjudged); over the cutline noise stays silent, a clear drop fires; N=1; remaining=0
mk4() { # dir N end_date scores-rows(tab-separated lines) cutline
  local d=$1; mkproj "$d" competition
  cfg "$d" '{"overseer_prefix":"x-overseer-","k9":{"N":'"$2"',"slots_per_day":3,"end_date":"'"$3"'","target_rank":2,"roles":["skeptic"]},'"$ROLES"'}'
  printf 'rank\tteam\tscore\tsubmissions\tbest_date\n1\ta\t900\t20\tx\n2\tb\t%s\t10\tx\n3\tc\t100\t1\tx\n' "$5" > "$d/.workflow/leaderboard.tsv"
  { printf 'date\tpkg\tscore\n'; for v in $4; do printf 'd\tp\t%s\n' "$v"; done; } > "$d/.workflow/scores.tsv"
}
P=$T/p4c1; mk4 "$P" 3 2026-10-03 "800 800 800 804 799" 809
run_watch "$P" 2026-10-01 f3
expect stall_needs_2N '[ $RC = 0 ] && grep -q "触发 0 个" <<<"$OUT" && grep -q "\"k9_last_judged\": 0" "$P/.workflow/k10-state.json"'
P=$T/p4c2; mk4 "$P" 3 2026-10-03 "800 790 810 795 805 800" 700
run_watch "$P" 2026-10-01 f4
expect stall_overline_noise_quiet '[ $RC = 0 ] && grep -q "触发 0 个" <<<"$OUT" && grep -q "\"k9_last_judged\": 6" "$P/.workflow/k10-state.json"'
P=$T/p4c3; mk4 "$P" 3 2026-10-03 "800 801 800 700 701 700" 700
run_watch "$P" 2026-10-01 f5
expect stall_overline_drop_fires '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT"'
P=$T/p4c4; mk4 "$P" 1 2026-10-03 "800 800" 809
run_watch "$P" 2026-10-01 f6
expect stall_N1 '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT"'
P=$T/p4c5; mk4 "$P" 3 2026-09-01 "800 800 800 804 799 799" 809
run_watch "$P" 2026-10-01 f7
expect stall_remaining0_under_line '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT"'
# 5b ext_count_above_pct: 10 low-submission teams, 4 above us; pct=40 -> threshold 4 fires, pct=50 -> 5 does not, both keys -> exit 2
P=$T/p5b; mkproj "$P" competition
{ printf 'rank\tteam\tscore\tsubmissions\tbest_date\n'; for i in 1 2 3 4; do printf '%s\tt%s\t%s\t2\tx\n' $i $i 900; done; for i in 5 6 7 8 9 10; do printf '%s\tt%s\t%s\t2\tx\n' $i $i 100; done; } > "$P/.workflow/leaderboard.tsv"
printf 'date\tpkg\tscore\nd\tp\t500\n' > "$P/.workflow/scores.tsv"
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"slots_per_day":3,"end_date":"2026-10-03","ext_k":5,"ext_count_above_pct":50,"roles":["skeptic"]},'"$ROLES"'}'
run_watch "$P" 2026-10-01 pa
expect pct_not_reached '[ $RC = 0 ] && grep -q "触发 0 个" <<<"$OUT"'
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"slots_per_day":3,"end_date":"2026-10-03","ext_k":5,"ext_count_above_pct":40,"roles":["skeptic"]},'"$ROLES"'}'
run_watch "$P" 2026-10-01 pb
expect pct_reached '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT" && grep -rq "4 队高于我们（阈值 4）" "$P/.workflow/reports/"'
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"slots_per_day":3,"end_date":"2026-10-03","ext_k":5,"ext_count_above":4,"ext_count_above_pct":40,"roles":["skeptic"]},'"$ROLES"'}'
run_watch "$P" 2026-10-01 pc
expect pct_both_keys '[ $RC = 2 ] && grep -q "只能留一个" <<<"$OUT"'
# 5 external position: below median of low-submission teams fires once (edge)
P=$T/p5; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"slots_per_day":3,"end_date":"2026-10-03","ext_k":5,"roles":["skeptic"]},'"$ROLES"'}'
printf 'rank\tteam\tscore\tsubmissions\tbest_date\n1\ta\t900\t2\tx\n2\tb\t880\t3\tx\n3\tc\t700\t30\tx\n' > "$P/.workflow/leaderboard.tsv"
printf 'date\tpkg\tscore\nd\tp\t850\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 i
expect pos_fire '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT" && grep -rq "外部位置" "$P/.workflow/reports/"'
run_watch "$P" 2026-10-01 j
expect pos_edge '[ $RC = 0 ] && grep -q "触发 0 个" <<<"$OUT"'
# 6 fixed_X fallback without leaderboard; neither computable -> exit 2
P=$T/p6; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":2,"fixed_X":6,"roles":["skeptic"]},'"$ROLES"'}'
printf 'date\tpkg\tscore\nd\tp\t10\nd\tp\t10\nd\tp\t12\nd\tp\t13\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 k
expect fixedX '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT" && grep -rq "合计增量 5.00 < X=6" "$P/.workflow/reports/"'
P=$T/p7; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":2,"roles":["skeptic"]},'"$ROLES"'}'
printf 'date\tpkg\tscore\nd\tp\t10\nd\tp\t10\nd\tp\t12\nd\tp\t13\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 l
expect k9_uncomputable '[ $RC = 2 ] && grep -q "算不出" <<<"$OUT"'
expect k9_error_recorded 'grep -q "\"last_k9_error\": \"20" "$P/.workflow/k10-state.json"'
# 6b2 configured K9 without data: never had any -> say so, exit 0; had it and lost it -> exit 2; calendar unaffected
P=$T/p7g; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":2,"fixed_X":-99,"ext_k":3,"target_rank":2,"day2_date":"2026-10-01","day2_cutline_pct":50,"roles":["skeptic"]},'"$ROLES"'}'
run_watch "$P" 2026-10-01 g1
expect gap_new_project '[ $RC = 0 ] && grep -q "未判：没有 scores.tsv" <<<"$OUT" && grep -q "没有 leaderboard.tsv" <<<"$OUT"'
run_watch "$P" 2026-10-01 g2
expect gap_new_project_stays_quiet '[ $RC = 0 ]'
printf 'date\tpkg\tscore\nd\tp\t850\n' > "$P/.workflow/scores.tsv"
printf 'rank\tteam\tscore\tsubmissions\tbest_date\n1\ta\t860\t9\tx\n' > "$P/.workflow/leaderboard.tsv"
run_watch "$P" 2026-10-01 g3
expect gap_short_board '[ $RC = 0 ] && grep -q "排行榜只有 1 行，不足 target_rank 2" <<<"$OUT" && ! grep -q "没有 scores.tsv" <<<"$OUT"'
printf '2\tb\t800\t9\tx\n' >> "$P/.workflow/leaderboard.tsv"
run_watch "$P" 2026-10-01 g4
expect gap_none_when_complete '[ $RC = 0 ] && ! grep -q "未判" <<<"$OUT" && grep -q "k9_position, k9_day2, k9_stall" <<<"$OUT"'
mv "$P/.workflow/leaderboard.tsv" "$P/lb"; run_watch "$P" 2026-10-01 g5
expect gap_board_lost '[ $RC = 2 ] && grep -q "没有 leaderboard.tsv.*以前有过" <<<"$OUT" && grep -q "k9_stall" <<<"$OUT"'
mv "$P/lb" "$P/.workflow/leaderboard.tsv"; mv "$P/.workflow/scores.tsv" "$P/sc"; run_watch "$P" 2026-10-01 g6
expect gap_scores_lost '[ $RC = 2 ] && grep -q "没有 scores.tsv.*以前有过" <<<"$OUT"'
mv "$P/sc" "$P/.workflow/scores.tsv"; run_watch "$P" 2026-10-01 g7
expect gap_recovers '[ $RC = 0 ] && ! grep -q "未判" <<<"$OUT"'
# 6c K9 error must not swallow a due calendar entry (verifier round 10 D)
P=$T/p7c; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","calendar":[{"id":"cz","date":"2026-01-01","roles":["skeptic"]}],"k9":{"N":2,"roles":["skeptic"]},'"$ROLES"'}'
printf 'date\tpkg\tscore\nd\tp\t10\nd\tp\t10\nd\tp\t12\nd\tp\t13\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 l2
expect cal_despite_k9 '[ $RC = 2 ] && grep -q "日历照常判" <<<"$OUT" && ls "$P"/.workflow/reports/*-skeptic-cz.md >/dev/null 2>&1'
# 6d failure: not in reports/, retried once next run, then given up; state saved
P=$T/p7d; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","calendar":[{"id":"cf","date":"2026-01-01","roles":["skeptic"]}],'"$ROLES"'}'
run_watch "$P" 2026-10-01 l3 K10_STUB_FAIL=1
expect fail_first '[ $RC = 1 ] && grep -q "失败第 1 次，下一轮重试" <<<"$OUT" && [ -z "$(ls "$P/.workflow/reports" 2>/dev/null)" ] && ls "$P"/.workflow/k10-failures/*-skeptic-cf.md >/dev/null 2>&1'
run_watch "$P" 2026-10-01 l4 K10_STUB_FAIL=1
expect fail_giveup '[ $RC = 1 ] && grep -q "失败 2 次，放弃" <<<"$OUT"'
run_watch "$P" 2026-10-01 l5
expect fail_no_rerun '[ $RC = 0 ] && grep -q "触发 0 个，待办 0 个" <<<"$OUT"'
# 6e retry succeeds on second run
P=$T/p7e; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","calendar":[{"id":"cr","date":"2026-01-01","roles":["skeptic"]}],'"$ROLES"'}'
run_watch "$P" 2026-10-01 l6 K10_STUB_FAIL=1
run_watch "$P" 2026-10-01 l7
expect retry_ok '[ $RC = 0 ] && grep -q "待办 1 个" <<<"$OUT" && ls "$P"/.workflow/reports/*-skeptic-cr.md >/dev/null 2>&1'
# 6f count_above + day2 criteria
P=$T/p7f; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"ext_k":5,"ext_count_above":2,"day2_date":"2026-10-01","day2_cutline_pct":3,"target_rank":1,"roles":["skeptic"]},'"$ROLES"'}'
printf 'rank\tteam\tscore\tsubmissions\tbest_date\n1\ta\t900\t2\tx\n2\tb\t880\t3\tx\n3\tc\t700\t4\tx\n4\td\t690\t4\tx\n5\te\t680\t4\tx\n' > "$P/.workflow/leaderboard.tsv"
printf 'date\tpkg\tscore\nd\tp\t850\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-09-30 l8
expect count_above '[ $RC = 0 ] && grep -rq "有 2 队高于我们" "$P/.workflow/reports/" && ! grep -rq "中位数" "$P/.workflow/reports/"'
run_watch "$P" 2026-10-01 l9
expect day2 '[ $RC = 0 ] && grep -rq "第 2 天对截线" "$P/.workflow/reports/"'
run_watch "$P" 2026-10-02 l10
expect day2_once '[ $RC = 0 ] && grep -q "触发 0 个" <<<"$OUT"'
# 6b malformed scores.tsv -> exit 2 with reason
P=$T/p6b; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":2,"fixed_X":6,"roles":["skeptic"]},'"$ROLES"'}'
printf 'date\tpkg\tscore\nd\tp\tabc\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 k2
expect bad_tsv '[ $RC = 2 ] && grep -q "判定失败" <<<"$OUT"'
# 6g J: K9 error after position judged must not persist position_fired (verifier round 11)
P=$T/p7g; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":1,"ext_k":5,"target_rank":10,"roles":["skeptic"]},'"$ROLES"'}'
printf 'rank\tteam\tscore\tsubmissions\tbest_date\n1\ta\t900\t2\tx\n2\tb\t880\t3\tx\n' > "$P/.workflow/leaderboard.tsv"
printf 'date\tpkg\tscore\nd\tp\t800\nd\tp\t801\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 j1
expect J_state_untouched '[ $RC = 2 ] && python3 -c "import json,sys;d=json.load(open(sys.argv[1], encoding=\"utf-8\"));sys.exit(0 if d[\"position_fired\"] is False and d[\"k9_last_judged\"]==0 else 1)" "$P/.workflow/k10-state.json"'
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":1,"ext_k":5,"target_rank":10,"fixed_X":5,"roles":["skeptic"]},'"$ROLES"'}'
run_watch "$P" 2026-10-01 j2
expect J_fires_after_fix '[ $RC = 0 ] && grep -rq "外部位置" "$P/.workflow/reports/"'
# 6h C crash paths: third party timeout, non-UTF-8 template -> no crash, state saved, retried, not rerun forever
P=$T/p7h; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","calendar":[{"id":"ct","date":"2026-01-01","roles":["skeptic"]}],"roles":{"skeptic":{"template":".workflow/templates/skeptic.md","timeout_s":1}}}'
run_watch "$P" 2026-10-01 j3 K10_STUB_SLEEP=3
expect C_timeout '[ $RC = 1 ] && grep -q "启动失败 TimeoutExpired" <<<"$OUT" && grep -q "\"attempts\": 1" "$P/.workflow/k10-state.json"'
P=$T/p7i; mkproj "$P" competition; printf '\xff\xfe\x00bad' > "$P/.workflow/templates/skeptic.md"
cfg "$P" '{"overseer_prefix":"x-overseer-","calendar":[{"id":"cu","date":"2026-01-01","roles":["skeptic"]}],'"$ROLES"'}'
run_watch "$P" 2026-10-01 j4
run_watch "$P" 2026-10-01 j5
run_watch "$P" 2026-10-01 j6
expect C_badtemplate '[ $RC = 0 ] && grep -q "触发 0 个，待办 0 个" <<<"$OUT" && [ -z "$(find "$T/log-j4" "$T/log-j5" "$T/log-j6" -type f)" ]'
# 6j A: the settings.json hook command itself. Every exit path is executed here: exec the script (normal),
# silent exit (missing script, not competition), block once (competition + script missing or no runnable Python,
# only where the script would have acted: Stop for the overseer, SubagentStop for K10 agent types), systemMessage
# otherwise. The block is skipped unless stop_hook_active is explicitly false, so a re-stop can never loop.
TPL=$(cd "$S/../templates" && pwd)/.claude/settings.json
jf() { python3 -c "import json,sys;print(json.loads(sys.argv[1]).get(sys.argv[2],''))" "$OUT" "$1" 2>/dev/null; } # field of OUT; empty if OUT is not one JSON object
blocks() { [ $RC = 0 ] && [ "$(jf decision)" = block ] && [ -n "$(jf reason)" ] && [ -n "$(jf systemMessage)" ]; }
notifies() { [ $RC = 0 ] && [ -z "$(jf decision)" ] && [ -n "$(jf systemMessage)" ]; }
hk() { # project input [env...] -- runs hook command $c with HOME=$H; stdout -> OUT (what CC parses), stderr -> ERR
  local q=$1 in=$2; shift 2
  OUT=$(printf '%s' "$in" | env HOME="$H" CLAUDE_PROJECT_DIR="$q" "$@" sh -c "$c" 2>"$T/hk.err"); RC=$?; ERR=$(cat "$T/hk.err")
}
for ev in Stop SubagentStop; do
  c=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1], encoding='utf-8'))['hooks'][sys.argv[2]][0]['hooks'][0]['command'])" "$TPL" "$ev")
  H=$T/home-$ev; mkdir -p "$H"
  if [ $ev = Stop ]; then
    FIRST='{"hook_event_name":"Stop","stop_hook_active":false}'; AGAIN='{"hook_event_name":"Stop","stop_hook_active":true}'
    OTHER=$FIRST; OTHER_ENV=DUAL_MODEL_ROLE=worker
  else
    FIRST='{"hook_event_name":"SubagentStop","stop_hook_active":false,"agent_type":"skeptic","agent_id":"t1","last_assistant_message":"S1 x"}'
    AGAIN='{"hook_event_name":"SubagentStop","stop_hook_active":true,"agent_type":"skeptic","agent_id":"t1","last_assistant_message":"S1 x"}'
    # critic is not a K10 type; the escaped look-alike inside the message must not be taken for agent_type
    OTHER='{"hook_event_name":"SubagentStop","last_assistant_message":"see \"agent_type\":\"skeptic\" \"stop_hook_active\": false","stop_hook_active":false,"agent_type":"critic","agent_id":"t2"}'
    OTHER_ENV=DUAL_MODEL_ROLE=overseer
  fi
  PC=$T/proj-comp-$ev; mkproj "$PC" competition
  PW=$T/proj-crlf-$ev; mkdir -p "$PW"; printf '# ctx\r\nworkflow-mode: competition\r\n' > "$PW/context.md"
  PN=$T/proj-plain-$ev; mkproj "$PN" project
  PE=$T/proj-nomode-$ev; mkdir -p "$PE"
  # script missing x competition: block once, the reason says how to fix; re-stop / other role or agent: notice only
  for q in "$PC" "$PW"; do
    hk "$q" "$FIRST" DUAL_MODEL_ROLE=overseer
    expect A_missing_competition_blocks_$(basename "$q") 'blocks && grep -q "未安装" <<<"$(jf reason)" && grep -q "WORKFLOW.md「K10 第三者」部署" <<<"$(jf reason)" && { [ $ev = SubagentStop ] || grep -qF "$q/.workflow/reports/" <<<"$(jf reason)"; }'
  done
  hk "$PC" "$AGAIN" DUAL_MODEL_ROLE=overseer
  expect A_missing_competition_restop_passes_$ev 'notifies && grep -q "未安装" <<<"$(jf systemMessage)"'
  hk "$PC" '{}' DUAL_MODEL_ROLE=overseer
  expect A_missing_competition_no_flag_passes_$ev 'notifies'
  hk "$PC" "$OTHER" "$OTHER_ENV"
  expect A_missing_competition_other_passes_$ev 'notifies && grep -q "未安装" <<<"$(jf systemMessage)"'
  if [ $ev = SubagentStop ]; then # K10_AGENT_TYPES widens / empties the list, as in k10-subagent-report.py
    hk "$PC" "$OTHER" "$OTHER_ENV" K10_AGENT_TYPES="verifier critic"; expect A_missing_agent_types_override_blocks 'blocks'
    hk "$PC" "$FIRST" DUAL_MODEL_ROLE=overseer K10_AGENT_TYPES=; expect A_missing_agent_types_empty_passes 'notifies'
    hk "$PC" '{"stop_hook_active":false,"agent_id":"t3"}' DUAL_MODEL_ROLE=overseer; expect A_missing_no_agent_type_passes 'notifies'
  fi
  # Windows-style or quoted paths in the project dir / HOME must still give valid JSON, or CC would fail open
  PB=$T/'C:\Users\me "q" proj'-$ev; mkproj "$PB" competition
  OUT=$(printf '%s' "$FIRST" | env HOME="$T/h\\\"$ev" CLAUDE_PROJECT_DIR="$PB" DUAL_MODEL_ROLE=overseer sh -c "$c" 2>/dev/null); RC=$?
  expect A_missing_backslash_path_still_json_$ev 'blocks && { [ $ev = SubagentStop ] || grep -qF "$PB/.workflow/reports/" <<<"$(jf reason)"; } && grep -qF "h\\\"$ev" <<<"$(jf systemMessage)"'
  # script missing x not competition: silent, as before (5fd0757)
  for q in "$PN" "$PE"; do
    hk "$q" "$FIRST" DUAL_MODEL_ROLE=overseer
    expect A_missing_silent_$(basename "$q") '[ $RC = 0 ] && [ -z "$OUT$ERR" ]'
  done
  # normal path: installed scripts really run
  mkdir -p "$H/.claude/scripts"; cp "$S"/k10-*.py "$H/.claude/scripts/"
  if [ $ev = Stop ]; then
    mkdir -p "$PC/.workflow/reports"; printf 'S1 x\n' > "$PC/.workflow/reports/r.md"
    hk "$PC" "$FIRST" DUAL_MODEL_ROLE=overseer
    expect A_installed_runs_$ev '[ $RC = 0 ] && [ "$(jf decision)" = block ] && grep -q "K10 强制回应" <<<"$(jf reason)" && grep -q "查了 1 份报告" <<<"$ERR"'
    rm -rf "$PC/.workflow/reports" "$PC/.workflow/k10-gate.json"
  else
    hk "$PC" "$FIRST" DUAL_MODEL_ROLE=overseer
    expect A_installed_runs_$ev '[ $RC = 0 ] && [ -z "$OUT" ] && ls "$PC"/.workflow/reports/*-skeptic-t1.md >/dev/null 2>&1 && grep -q "k10-subagent-report.*写入" <<<"$ERR"'
    rm -rf "$PC/.workflow/reports"
  fi
  # Windows (2026-09-29 MSI): Git Bash finds a Store stub named python3 that only prints "Python was not found".
  # The hook must probe that the interpreter really runs and fall back to python, not fail open silently.
  B=$T/bin-$ev; mkdir -p "$B"; REALPY=$(command -v python3)
  printf '#!/bin/sh\necho "Python was not found"\nexit 9009\n' > "$B/python3"; ln -sf "$REALPY" "$B/python"; chmod +x "$B/python3"
  E=$T/empty-$ev; mkdir -p "$E"
  hk "$E" '{"agent_type":"x","stop_hook_active":false}' DUAL_MODEL_ROLE=overseer PATH="$B:$PATH"
  expect A_stub_python3_falls_back_$ev '[ $RC = 0 ] && ! grep -q "Python was not found" <<<"$OUT$ERR" && grep -q "k10-" <<<"$ERR"'
  # no runnable Python x competition: block once; re-stop / other: notice; not competition: notice as before
  rm -f "$B/python"; printf '#!/bin/sh\nexit 9009\n' > "$B/python"; chmod +x "$B/python"
  hk "$PC" "$FIRST" DUAL_MODEL_ROLE=overseer PATH="$B:$PATH"
  expect A_no_python_competition_blocks_$ev 'blocks && grep -q "Python" <<<"$(jf reason)" && ! grep -q "未安装" <<<"$OUT"'
  hk "$PC" "$AGAIN" DUAL_MODEL_ROLE=overseer PATH="$B:$PATH"
  expect A_no_python_competition_restop_passes_$ev 'notifies && grep -q "Python" <<<"$(jf systemMessage)"'
  hk "$PC" "$OTHER" "$OTHER_ENV" PATH="$B:$PATH"
  expect A_no_python_competition_other_passes_$ev 'notifies && grep -q "Python" <<<"$(jf systemMessage)"'
  for q in "$PN" "$PE"; do
    hk "$q" "$FIRST" DUAL_MODEL_ROLE=overseer PATH="$B:$PATH"
    expect A_no_python_says_so_$(basename "$q") 'notifies && grep -q "Python" <<<"$(jf systemMessage)" && ! grep -q "未安装" <<<"$OUT"'
  done
done
# 7 proposer isolation: cwd outside project, project path not in prompt
P=$T/p8; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","calendar":[{"id":"c9","date":"2026-01-01","roles":["proposer"]}],'"$ROLES"'}'
run_watch "$P" 2026-10-01 m
expect iso_cwd '! grep -q "CWD: $P" "$T/log-m/call-0.txt" && grep -q "PROPOSER TEMPLATE" "$T/log-m/call-0.txt" && ! grep -q "$P" "$T/log-m/call-0.txt"'
# 8 judging-chain keys / optional `local` column / noise band (taskbook C T1, T2a, T5).
# Every case asserts "no exception, the other K9 criteria still give their result" (RC=0 + the expected trigger).
ONE='"roles":{"skeptic":{"template":".workflow/templates/skeptic.md"}}'
mk8() { # dir k9-extra-json leaderboard-rows scores-file-content
  local d=$1; mkproj "$d" competition
  cfg "$d" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"ext_k":5,"ext_count_above":2'"$2"',"roles":["skeptic"]},'"$ONE"'}'
  printf 'rank\tteam\tscore\tsubmissions\tbest_date\n%b' "$3" > "$d/.workflow/leaderboard.tsv"
  printf '%b' "$4" > "$d/.workflow/scores.tsv"
}
rep() { cat "$1"/.workflow/reports/*.md 2>/dev/null | sed -n 2p; }
BD='1\ta\t0.25\t2\tx\n2\tb\t0.22\t3\tx\n3\tc\t0.10\t4\tx\n'
# 8a regression: old-format inputs (no new keys, no local column, unique pkgs) -> reason text identical to the pre-change script
P=$T/p8a; mk8 "$P" '' '1\ta\t900\t2\tx\n2\tb\t880\t3\tx\n3\tc\t700\t4\tx\n' 'date\tpkg\tscore\nd\tp1\t850\n'
run_watch "$P" 2026-10-01 r1
expect old_format_pos_verbatim '[ $RC = 0 ] && [ "$(rep "$P")" = "# skeptic 报告（外部位置：最好分 850.00 < 提交 ≤5 次队伍的中位数 880.00（3 队）；提交 ≤5 次的队伍里有 2 队高于我们（阈值 2））" ]'
expect old_keys_missing_summary 'grep -q "评判链：计分确定=未知，可见→终评=unknown）" <<<"$OUT" && ! grep -q "本地分" <<<"$OUT"'
P=$T/p8a2; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"day2_date":"2026-10-01","day2_cutline_pct":3,"target_rank":1,"roles":["skeptic"]},'"$ONE"'}'
printf 'rank\tteam\tscore\tsubmissions\tbest_date\n1\ta\t900\t2\tx\n' > "$P/.workflow/leaderboard.tsv"
printf 'date\tpkg\tscore\nd\tp1\t850\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 r2
expect old_format_day2_verbatim '[ $RC = 0 ] && [ "$(rep "$P")" = "# skeptic 报告（第 2 天对截线：最好分 850.00 < 截线 900.00 × (1 − 3%) = 873.00）" ]'
P=$T/p8a3; mk4 "$P" 3 2026-10-03 "800 800 800 801 800 801" 890
awk 'BEGIN{FS=OFS="\t"} NR>1{$2="p" NR} 1' "$P/.workflow/scores.tsv" > "$P/s" && mv "$P/s" "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 r3
expect old_format_stall_verbatim '[ $RC = 0 ] && [ "$(rep "$P")" = "# skeptic 报告（停滞：近 3 包均值增量 0.67，÷3×剩余 6 名额 = 1.33 < 距截线 89.00）" ]'
# 8b local column: header present but every value empty -> no error, stall still fires exactly as without the column
P=$T/p8b; mk4 "$P" 3 2026-10-03 "800 800 800 801 800 801" 890
awk 'BEGIN{FS=OFS="\t"} NR==1{print $0, "local"; next} {print $0, ""}' "$P/.workflow/scores.tsv" > "$P/s" && mv "$P/s" "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 r4
expect local_empty_no_error '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT" && grep -q "本地分 0 行" <<<"$OUT" && ls "$P"/.workflow/reports/*-skeptic-stall-6.md >/dev/null 2>&1'
# 8c local column partly missing (short rows), partly non-numeric -> counted as "no local score", K9 position still fires
P=$T/p8c; mk8 "$P" '' "$BD" 'date\tpkg\tscore\tlocal\nd\ta\t0.20\t0.37\nd\tb\t0.15\nd\tc\t0.17\tabc\n'
run_watch "$P" 2026-10-01 r5
expect local_bad_no_error '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT" && grep -q "本地分 1 行（1 行非数字，按无本地分算）" <<<"$OUT" && grep -q "外部位置" <<<"$(rep "$P")"'
# 8d illegal judging-chain values -> treated as unknown, said so in the summary, K9 still fires
P=$T/p8d; mk8 "$P" ',"scoring_deterministic":"yes","vis_final_relation":"maybe","n_vis":0' "$BD" 'date\tpkg\tscore\nd\ta\t0.20\n'
run_watch "$P" 2026-10-01 r6
expect chain_bad_values_no_error '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT" && grep -q "不是布尔，按未知处理" <<<"$OUT" && grep -q "按 unknown 处理" <<<"$OUT" && grep -q "n_vis=0 不是正数" <<<"$OUT"'
# 8e noise band from n_vis (pass-rate metric): sampling sigma printed with the in/out-of-band verdict
P=$T/p8e; mk8 "$P" ',"n_vis":60,"vis_final_relation":"split"' "$BD" 'date\tpkg\tscore\nd\ta\t0.20\n'
run_watch "$P" 2026-10-01 r7
expect noise_sampling '[ $RC = 0 ] && grep -q "抽样 σ=0.0516（n_vis=60" <<<"$(rep "$P")" && grep -q "差距 0.02 = 0.4σ（取较大的 σ），在 2σ 内" <<<"$(rep "$P")" && grep -q "可见→终评=split，n_vis=60" <<<"$OUT"'
# 8f noise band from same-pkg resubmissions (repeat measurements), no n_vis
P=$T/p8f; mk8 "$P" '' "$BD" 'date\tpkg\tscore\nd\tv6\t0.20\nd\tv6\t0.15\nd\tv14\t0.17\nd\tv14\t0.12\n'
run_watch "$P" 2026-10-01 r8
expect noise_rerun '[ $RC = 0 ] && grep -q "运行 σ=0.0354（同包重交 2 组）" <<<"$(rep "$P")"'
# 8g deterministic scoring -> no noise band even with n_vis and resubmissions
P=$T/p8g; mk8 "$P" ',"n_vis":60,"scoring_deterministic":true' "$BD" 'date\tpkg\tscore\nd\tv6\t0.20\nd\tv6\t0.15\n'
run_watch "$P" 2026-10-01 r9
expect noise_deterministic_silent '[ $RC = 0 ] && grep -q "外部位置" <<<"$(rep "$P")" && ! grep -q "噪声带" <<<"$(rep "$P")" && grep -q "计分确定=是" <<<"$OUT"'
# 8h zero-variance resubmissions (identical scores) -> sigma 0 is not printed; trigger unchanged
P=$T/p8h; mk8 "$P" '' "$BD" 'date\tpkg\tscore\nd\tv6\t0.20\nd\tv6\t0.20\n'
run_watch "$P" 2026-10-01 r10
expect noise_zero_variance '[ $RC = 0 ] && grep -q "外部位置" <<<"$(rep "$P")" && ! grep -q "噪声带" <<<"$(rep "$P")"'
# 8i n_vis but score outside 0..1 -> says the sampling band cannot be derived; day2 reason carries the band too
P=$T/p8i; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"n_vis":1000,"day2_date":"2026-10-01","day2_cutline_pct":3,"target_rank":1,"roles":["skeptic"]},'"$ONE"'}'
printf 'rank\tteam\tscore\tsubmissions\tbest_date\n1\ta\t900\t2\tx\n' > "$P/.workflow/leaderboard.tsv"
printf 'date\tpkg\tscore\nd\tv1\t850\nd\tv1\t846\n' > "$P/.workflow/scores.tsv"
run_watch "$P" 2026-10-01 r11
expect noise_day2_and_not_derivable '[ $RC = 0 ] && grep -q "第 2 天对截线" <<<"$(rep "$P")" && grep -q "抽样噪声推不出（最好分 850 不在 0–1" <<<"$(rep "$P")" && grep -q "运行 σ=2.83" <<<"$(rep "$P")" && grep -q "超出 2σ" <<<"$(rep "$P")"'
# 8k both noise sources at once: sampling σ=0.0516 > rerun σ=0.0354; gap 0.09 is 1.7σ of the larger (inside 2σ)
#    but 2.5σ of the smaller (outside), so taking the smaller σ would fail here
P=$T/p8k; mk8 "$P" ',"n_vis":60' '1\ta\t0.30\t2\tx\n2\tb\t0.29\t3\tx\n3\tc\t0.10\t4\tx\n' 'date\tpkg\tscore\nd\tv6\t0.20\nd\tv6\t0.15\n'
run_watch "$P" 2026-10-01 r13
expect noise_two_sources_takes_larger '[ $RC = 0 ] && grep -q "抽样 σ=0.0516.*运行 σ=0.0354.*差距 0.09 = 1.7σ（取较大的 σ），在 2σ 内" <<<"$(rep "$P")"'
# 8l count-above gap is measured to the threshold team: ups[thr-1]=0.40, median=0.275, ups[-1]=0.25 all differ
P=$T/p8l; mk8 "$P" '' '1\ta\t0.50\t2\tx\n2\tb\t0.40\t2\tx\n3\tc\t0.30\t2\tx\n4\td\t0.25\t2\tx\n5\te\t0.10\t2\tx\n6\tf\t0.05\t2\tx\n' 'date\tpkg\tscore\nd\tv6\t0.20\nd\tv6\t0.15\n'
run_watch "$P" 2026-10-01 r14
expect count_gap_is_threshold_team '[ $RC = 0 ] && grep -q "中位数 0.28（6 队）（噪声带：运行 σ=0.0354（同包重交 1 组）；差距 0.075 = " <<<"$(rep "$P")" && grep -q "有 4 队高于我们（阈值 2）（噪声带：运行 σ=0.0354（同包重交 1 组）；差距 0.2 = 5.7σ" <<<"$(rep "$P")"'
# 8m best exactly 0 with n_vis -> sampling σ said to be underivable (not silently 0); pkg grouped after strip ("v6" == "v6 ")
P=$T/p8m; mk8 "$P" ',"n_vis":60' "$BD" 'date\tpkg\tscore\nd\tv6\t0\nd\tv6 \t-0.05\n'
run_watch "$P" 2026-10-01 r15
expect noise_binomial_endpoint_and_pkg_strip '[ $RC = 0 ] && grep -q "抽样噪声推不出（最好分 0 在端点上" <<<"$(rep "$P")" && grep -q "运行 σ=0.0354（同包重交 1 组）" <<<"$(rep "$P")"'
# 8j leaderboard-history/ is for the scout only: a malformed snapshot there must not affect the watch
P=$T/p8j; mk8 "$P" '' "$BD" 'date\tpkg\tscore\nd\ta\t0.20\n'
mkdir -p "$P/.workflow/leaderboard-history"; printf 'garbage\tnot\ta\tboard\n1\tx\n' > "$P/.workflow/leaderboard-history/20261101T0000Z.tsv"
run_watch "$P" 2026-10-01 r12
expect history_dir_ignored '[ $RC = 0 ] && grep -q "触发 1 个" <<<"$OUT" && grep -q "排行榜 3 行" <<<"$OUT"'
# 8z names written by one side and read by the other must match verbatim (judging-chain keys and enum values)
TPL=$(cd "$S/../templates" && pwd)
K9ROW=$(grep '^| K9 |' "$TPL/.workflow/overseer.md")
ENUMS=$(python3 -c "import ast,sys;src=open(sys.argv[1],encoding='utf-8').read();print(' '.join(ast.literal_eval(src.split('VIS_FINAL_RELATIONS = ',1)[1].split(')',1)[0]+')')))" "$S/k10-watch.py")
expect chain_enum_matches_k9_row '[ "$ENUMS" = "same split shifted unknown" ] && ( for v in $ENUMS; do grep -qF "\`$v\`" <<<"$K9ROW" || exit 1; done )'
expect chain_keys_three_places '( for k in scoring_deterministic vis_final_relation n_vis; do grep -qF "\`$k\`" <<<"$K9ROW" && grep -qF "\"$k\"" "$TPL/.workflow/k10.example.json" && grep -qF "\"$k\"" "$S/k10-watch.py" || exit 1; done )'
# both directions: the English enum set (script) == the K9-row mapping keys, and the K9-row Chinese labels == competition.md's four words
expect chain_enum_cn_both_ways 'python3 - "$S/k10-watch.py" "$TPL/.workflow/overseer.md" "$TPL/.workflow/competition.md" <<"PY"
import ast, re, sys
src, ov, comp = (open(f, encoding="utf-8").read() for f in sys.argv[1:4])
enums = set(ast.literal_eval(src.split("VIS_FINAL_RELATIONS = ", 1)[1].split(")", 1)[0] + ")"))
row = next(l for l in ov.splitlines() if l.startswith("| K9 |"))
inner = row.split("`vis_final_relation`（", 1)[1].split("）", 1)[0]
pairs = dict(re.fullmatch(r"`([a-z]+)` (\S+)", p.strip()).groups() for p in inner.split(" / "))
line = next(l for l in comp.splitlines() if "四选一" in l)
cn = [w.strip() for w in line.split("用这四个词：", 1)[1].split("。", 1)[0].split(" / ")]
ok = set(pairs) == enums and set(pairs.values()) == set(cn) and len(cn) == len(set(cn)) == len(enums)
sys.exit(0 if ok else 1)
PY'
expect local_col_two_places 'grep "^- \*\*数据文件\*\*" "$TPL/WORKFLOW.md" | grep -qF "\`local\`" && grep -qF "\"local\"" "$S/k10-watch.py"'
# 9 end_date notice (2026-12-06 brief k10-end-date): past end_date -> one reminder report + doorbell; not before; not twice;
#   a new end_date re-arms; an existing notice file is not overwritten (crash between write and state save); bad date -> exit 2
P=$T/p9; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"slots_per_day":1,"end_date":"2026-10-03","roles":["skeptic"]},'"$ROLES"'}'
EN="$P/.workflow/reports/k10-end-date-2026-10-03.md"
run_watch "$P" 2026-10-03 e1
expect end_on_day_quiet '[ $RC = 0 ] && grep -q "end_date:2026-10-03" <<<"$OUT" && [ ! -e "$EN" ] && [ -z "$(ls "$T/log-e1")" ]'
run_watch "$P" 2026-10-04 e2
expect end_past_notice '[ $RC = 0 ] && [ -f "$EN" ] && grep -q "到期提醒" <<<"$OUT" && grep -q "门铃：已送达" <<<"$OUT" && grep -qF "$EN" "$T/log-e2/call-0.txt" && [ "$(ls "$T/log-e2" | wc -l)" = 1 ]'
expect end_notice_body 'grep -q "^S1 .*2026-10-03" "$EN" && grep -q "摘" "$EN" && grep -q "下一个日期" "$EN" && grep -q "\"2026-10-03\"" "$P/.workflow/k10-state.json"'
expect end_notice_gate 'G0=$(cd "$P" && env -u DUAL_MODEL_ROLE CLAUDE_PROJECT_DIR="$P" python3 "$S/k10-stop-gate.py" --check </dev/null 2>&1); grep -q "k10-end-date-2026-10-03.md 缺" <<<"$G0"'
mkdir -p "$P/.workflow/responses"; echo "S1 交用户：改到 2026-10-10" > "$P/.workflow/responses/k10-end-date-2026-10-03.md"
expect end_notice_answerable 'G0=$(cd "$P" && env -u DUAL_MODEL_ROLE CLAUDE_PROJECT_DIR="$P" python3 "$S/k10-stop-gate.py" --check </dev/null 2>&1); grep -q "未回应 0 份" <<<"$G0"'
run_watch "$P" 2026-10-05 e3
expect end_once '[ $RC = 0 ] && [ -z "$(ls "$T/log-e3")" ] && ! grep -q "到期提醒：" <<<"$OUT" && [ "$(ls "$P/.workflow/reports" | wc -l)" = 1 ]'
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"slots_per_day":1,"end_date":"2026-10-10","roles":["skeptic"]},'"$ROLES"'}'
run_watch "$P" 2026-10-06 e4
expect end_moved_quiet '[ $RC = 0 ] && grep -q "end_date:2026-10-10" <<<"$OUT" && [ -z "$(ls "$T/log-e4")" ]'
run_watch "$P" 2026-10-11 e5
expect end_rearmed '[ $RC = 0 ] && [ -f "$P/.workflow/reports/k10-end-date-2026-10-10.md" ] && grep -q "门铃：已送达" <<<"$OUT"'
P=$T/p9b; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"slots_per_day":1,"end_date":"2026-10-03","roles":["skeptic"]},'"$ROLES"'}'
mkdir -p "$P/.workflow/reports"; echo "S1 KEEP-ME" > "$P/.workflow/reports/k10-end-date-2026-10-03.md"
run_watch "$P" 2026-10-04 e6
expect end_crash_no_overwrite '[ $RC = 0 ] && grep -q "KEEP-ME" "$P/.workflow/reports/k10-end-date-2026-10-03.md" && [ "$(ls "$T/log-e6" | wc -l)" = 1 ]'
run_watch "$P" 2026-10-05 e7
expect end_crash_then_once '[ -z "$(ls "$T/log-e7")" ]'
P=$T/p9c; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","calendar":[{"id":"cb","date":"2026-10-01","roles":["skeptic"]}],"k9":{"N":50,"slots_per_day":1,"end_date":"2026/10/03","roles":["skeptic"]},'"$ROLES"'}'
run_watch "$P" 2026-10-04 e8
expect end_bad_date '[ $RC = 2 ] && grep -q "end_date.*不是 YYYY-MM-DD" <<<"$OUT" && ls "$P"/.workflow/reports/*-skeptic-cb.md >/dev/null 2>&1 && ! ls "$P"/.workflow/reports/k10-end-date-* >/dev/null 2>&1'
P=$T/p9d; mkproj "$P" competition
cfg "$P" '{"overseer_prefix":"x-overseer-","k9":{"N":50,"slots_per_day":1,"roles":["skeptic"]},'"$ROLES"'}'
run_watch "$P" 2026-10-04 e9
expect end_absent_not_checked '[ $RC = 0 ] && ! grep -q "end_date" <<<"$OUT" && [ ! -d "$P/.workflow/reports" ]'
# ---------------- stop gate
G() { OUT=$(cd "$1" && echo "{\"stop_hook_active\": ${3:-false}}" | env DUAL_MODEL_ROLE="$2" CLAUDE_PROJECT_DIR="$1" python3 "$S/k10-stop-gate.py" 2>&1); }
P=$T/g1; mkdir -p "$P/.workflow/reports" "$P/.workflow/responses"
G "$P" overseer; expect gate_empty '! grep -q block <<<"$OUT" && grep -q "查了 0 份报告" <<<"$OUT"'
printf 'S1 a\nS2 b\nS10 c\n' > "$P/.workflow/reports/r1.md"
G "$P" worker;   expect gate_worker '! grep -q block <<<"$OUT"'
G "$P" overseer; expect gate_noresp 'grep -q "\"decision\": \"block\"" <<<"$OUT" && grep -q "无回应文件" <<<"$OUT"'
printf 'S1 接受 理由\nS2 驳回 理由\nS1 提到 S10 但没表态\n' > "$P/.workflow/responses/r1.md"
G "$P" overseer; expect gate_partial 'grep -q "缺 S10" <<<"$OUT" && ! grep -q "缺 S1[,）]" <<<"$OUT"'
printf 'S10 部分接受\n' >> "$P/.workflow/responses/r1.md"
G "$P" overseer; expect gate_done '! grep -q block <<<"$OUT" && [ ! -f "$P/.workflow/k10-gate.json" ]'
printf 'S3 x\n' > "$P/.workflow/reports/r2.md"
G "$P" overseer false; G "$P" overseer true; G "$P" overseer true
expect gate_3rd 'grep -q "第 3/3 次" <<<"$OUT"'
G "$P" overseer true; expect gate_release '! grep -q "\"decision\"" <<<"$OUT" && grep -q "systemMessage" <<<"$OUT" && grep -q "这次放行" <<<"$OUT"'
G "$P" overseer false; expect gate_newturn_resets 'grep -q "本回合第 1/3 次" <<<"$OUT"'
# Windows locale (2026-09-29 MSI): stdout defaulted to GBK, CC can't parse the JSON and silently lets the turn end.
# PYTHONIOENCODING=gbk reproduces that locale here; the block JSON must still be UTF-8.
BYTES=$T/gate-gbk.out
(cd "$P" && echo '{"stop_hook_active": false}' | env PYTHONIOENCODING=gbk DUAL_MODEL_ROLE=overseer CLAUDE_PROJECT_DIR="$P" python3 "$S/k10-stop-gate.py" > "$BYTES" 2>/dev/null)
expect gate_stdout_utf8_under_gbk 'python3 -c "import json,sys;d=json.loads(open(sys.argv[1],\"rb\").read().decode(\"utf-8\"));sys.exit(0 if d[\"decision\"]==\"block\" and \"回应\" in d[\"reason\"] else 1)" "$BYTES"'
OUT=$(cd "$P" && env -u DUAL_MODEL_ROLE CLAUDE_PROJECT_DIR="$P" python3 "$S/k10-stop-gate.py" --check < /dev/null 2>&1)
expect gate_check_readonly 'grep -q "r2.md 缺 (无回应文件)" <<<"$OUT" && ! grep -q decision <<<"$OUT" && grep -q "\"count\": 1" "$P/.workflow/k10-gate.json"'
# ---------------- subagent report
R() { OUT=$(echo "$2" | env CLAUDE_PROJECT_DIR="$1" python3 "$S/k10-subagent-report.py" 2>&1); }
P=$T/r1; mkdir -p "$P"
R "$P" '{"agent_type":"critic","agent_id":"a1","last_assistant_message":"x"}'
expect rep_skip_critic '[ ! -d "$P/.workflow/reports" ] && grep -q "跳过" <<<"$OUT"'
R "$P" '{"agent_type":"skeptic","agent_id":"a2","last_assistant_message":"S1 原文"}'
R "$P" '{"agent_type":"skeptic","agent_id":"a3","last_assistant_message":"S1 第二份"}'
expect rep_two 'ls "$P"/.workflow/reports/*-skeptic-a2.md "$P"/.workflow/reports/*-skeptic-a3.md >/dev/null && grep -q "S1 原文" "$P"/.workflow/reports/*-a2.md'
R "$P" '{"agent_type":"verifier","agent_id":"a4","agent_transcript_path":"/t.jsonl"}'
expect rep_nomsg 'grep -q "没有 last_assistant_message" "$P"/.workflow/reports/*-a4.md'
# Windows locale: CC sends UTF-8 on stdin; under a GBK default the report text would be mangled.
echo '{"agent_type":"skeptic","agent_id":"a5","last_assistant_message":"S1 中文原文"}' | env PYTHONIOENCODING=gbk CLAUDE_PROJECT_DIR="$P" python3 "$S/k10-subagent-report.py" >/dev/null 2>&1
expect rep_stdin_utf8_under_gbk 'grep -q "S1 中文原文" "$P"/.workflow/reports/*-a5.md'
if [ "$fail" -eq 0 ]; then echo "checked $n cases: all passed"; exit 0; fi
echo "checked $n cases: $fail failed"; exit 1
