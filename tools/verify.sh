#!/usr/bin/env bash
# verify — the checker, the tier checks (the layout and the engine compile;
# a real frame runs compiled), the suite, the benchmarks, and the gate (no
# regression above 20% against tools/bench_baseline.json).
set -u
cd "$(dirname "$0")/.."
OLANG="${OLANG:-../../olang/target/release/olang}"
fail=0
run() { local name="$1"; shift; if "$@" > ".build/verify-$name.log" 2>&1; then printf '%-12s ok\n' "$name"; else printf '%-12s FAIL (.build/verify-%s.log)\n' "$name" "$name"; fail=1; fi; }
mkdir -p .build
run check "$OLANG" check .
run tier "$OLANG" check --tier lib/layout.ol
run tier-engine "$OLANG" check --tier lib/engine.ol
run tier-frame "$OLANG" tools/tier_frame.ol
run suite "$OLANG" test
run bench "$OLANG" tools/bench.ol 5
run scroll "$OLANG" tools/bench_table.ol 240
OLANG="$OLANG" run gate "$OLANG" tools/gate.ol
cat .build/verify-bench.log .build/verify-scroll.log
exit $fail
