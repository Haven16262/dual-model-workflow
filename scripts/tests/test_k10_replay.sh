#!/usr/bin/env bash
# Replay tests: synthetic scenarios fed day by day to k10-watch.py through k10_replay.py (taskbook C §3 ①).
# Scenarios 1 and 2 pin KNOWN GAPS of the current K9 (deferred item T2b): they assert that nothing fires.
# When T2b lands, those two assertions must flip; do not read them as "passes = fine".
# Output: "checked N cases: all passed" or failures; exit 1 on failure.
set -u
S=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; fail=0; OUT=""; RC=0
expect() { local name=$1; shift; n=$((n+1)); if ! eval "$@"; then fail=$((fail+1)); echo "FAIL $name"; printf '%s\n' "$OUT" | tail -8 | sed 's/^/    /'; fi; }
scen() { # dir k9-json leaderboard-cutline rows(lines "date pkg score [local] [final]", header given as $5)
  local d=$1; mkdir -p "$d"
  printf '{"overseer_prefix":"x-overseer-","k9":%s,"roles":{"skeptic":{"template":".workflow/templates/skeptic.md"}}}\n' "$2" > "$d/k10.json"
  printf 'rank\tteam\tscore\tsubmissions\tbest_date\n1\ta\t0.95\t9\tx\n2\tb\t%s\t9\tx\n' "$3" > "$d/leaderboard.tsv"
  { printf '%s\n' "$5"; printf '%s\n' "$4"; } | tr ' ' '\t' > "$d/rows.tsv"
}
replay() { OUT=$(python3 "$S/k10_replay.py" "$1" 2>&1); RC=$?; }
K9='{"N":2,"slots_per_day":2,"end_date":"2026-12-31","target_rank":2,"roles":["skeptic"]}'

# 1 visible climbs past the cutline while the final score stays flat -> K9 has nothing to see (final is invisible to it)
scen "$T/s1" "$K9" 0.80 "2026-11-01 v1 0.70 0.70
2026-11-01 v2 0.72 0.70
2026-11-02 v3 0.74 0.70
2026-11-02 v4 0.76 0.70
2026-11-03 v5 0.78 0.70
2026-11-03 v6 0.80 0.70
2026-11-04 v7 0.82 0.70
2026-11-04 v8 0.84 0.70" "date pkg score final"
replay "$T/s1"
expect s1_runs_every_day '[ $RC = 0 ] && grep -q "回放 4 天，K9 判定失败 0 天" <<<"$OUT"'
expect s1_known_gap_silent '! grep -q "k9_stall" <<<"$OUT" && grep -q "2026-11-04 rc=0 触发 无 可见最好 0.84 终评最好 0.7" <<<"$OUT"'

# 2 over the cutline and flat -> the stall rule never fires (gap <= 0 and gain >= 0; review item A2)
scen "$T/s2" "$K9" 0.80 "2026-11-01 v1 0.85
2026-11-01 v2 0.85
2026-11-02 v3 0.85
2026-11-02 v4 0.85
2026-11-03 v5 0.85
2026-11-03 v6 0.85" "date pkg score"
replay "$T/s2"
expect s2_runs_every_day '[ $RC = 0 ] && grep -q "回放 3 天，K9 判定失败 0 天" <<<"$OUT"'
expect s2_known_gap_silent '! grep -q "k9_stall" <<<"$OUT"'

# 3 local on a different scale (negated logloss) than the visible score -> identical replay with and without the column
ROWS3="2026-11-01 v1 800 -0.41
2026-11-01 v2 800 -0.40
2026-11-02 v3 801 -0.39
2026-11-02 v4 800 -0.38
2026-11-03 v5 800 -0.37
2026-11-03 v6 801 -0.36"
scen "$T/s3" "$K9" 890 "$ROWS3" "date pkg score local"
scen "$T/s3b" "$K9" 890 "$(sed 's/ [^ ]*$//' <<<"$ROWS3")" "date pkg score"
replay "$T/s3"; OUT3=$OUT; RC3=$RC
replay "$T/s3b"
expect s3_local_scale_no_error '[ $RC3 = 0 ] && grep -q "K9 判定失败 0 天" <<<"$OUT3" && grep -q "k9_stall" <<<"$OUT3"'
expect s3_local_does_not_change_triggers '[ "$OUT3" = "$OUT" ]'

# 4 the driver itself: a malformed visible score on day 2 is reported as a failed day, exit 1
scen "$T/s4" "$K9" 0.80 "2026-11-01 v1 0.70
2026-11-02 v2 abc" "date pkg score"
replay "$T/s4"
expect driver_reports_failure '[ $RC = 1 ] && grep -q "K9 判定失败 1 天" <<<"$OUT"'

if [ "$fail" -eq 0 ]; then echo "checked $n cases: all passed"; exit 0; fi
echo "checked $n cases: $fail failed"; exit 1
