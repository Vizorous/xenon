#!/usr/bin/env python3
# Turns the "XENON-PERF <key> <value> <limit> <unit>" lines of a `perf` or `soak`
# self-test log into docs/xenon-verify/perf-<date>.md (one section per run,
# appended) and appends them to docs/xenon-verify/perf-history.tsv
# (date, mode, build, scenario, metric, value, unit, limit) as
# docs/xenon-test-suite.md section 6 describes. A limit of 0 means "recorded
# only". Usage: xn_perf_report.py <log> <verify dir> <app path> <phase>
import datetime, os, re, subprocess, sys

log, out_dir, app, phase = sys.argv[1:5]
rows = []
for line in open(log, errors='replace'):
    m = re.match(r'XENON-PERF (\S+) (-?[\d.]+) (-?[\d.]+) (\S+)', line)
    if m:
        rows.append((m.group(1), float(m.group(2)), float(m.group(3)), m.group(4)))
fails = [l.strip() for l in open(log, errors='replace') if 'XENON-SELFTEST FAIL' in l]
build = 'REL' if '/out/Release/' in app else 'DEV'
now = datetime.datetime.now()
day = now.strftime('%Y-%m-%d')
os.makedirs(out_dir, exist_ok=True)
try:
    rev = subprocess.run(['git', '-C', out_dir, 'rev-parse', '--short', 'HEAD'],
                         capture_output=True, text=True).stdout.strip()
except OSError:
    rev = ''
md = os.path.join(out_dir, 'perf-%s.md' % day)
new = not os.path.exists(md)
with open(md, 'a') as f:
    if new:
        f.write('# Xenon quiet-mode performance, %s\n\n' % day)
        f.write('Quiet mode (`run_selftests.sh perf` / `soak`): background app on the Testing '
                'Display, Reduce Motion forced on by the self-test (Space switches are the '
                'swap, not the slide animation). Limits: `testdata/fullmode/thresholds.env` '
                '(%s column); 0 = recorded only. Memory "total" = browser plus its child '
                'processes (physical footprint), "browser" = resident size of the browser '
                'process.\n' % build)
    f.write('\n## %s, %s build, %s%s\n\n' % (phase, build, now.strftime('%H:%M'),
                                             ', commit ' + rev if rev else ''))
    if not rows:
        f.write('No XENON-PERF lines (the phase did not run to the end; see %s).\n' % log)
    else:
        f.write('| Metric | Value | Limit | Result |\n|---|---|---|---|\n')
        for key, value, limit, unit in rows:
            result = '' if limit <= 0 else ('PASS' if 0 <= value <= limit else 'FAIL')
            lim = '' if limit <= 0 else '%g %s' % (limit, unit)
            f.write('| %s | %.1f %s | %s | %s |\n' % (key, value, unit, lim, result))
    if fails:
        f.write('\nFailed checks:\n\n' + ''.join('- `%s`\n' % x for x in fails[:20]))
tsv = os.path.join(out_dir, 'perf-history.tsv')
new_tsv = not os.path.exists(tsv)
with open(tsv, 'a') as f:
    if new_tsv:
        f.write('date\tmode\tbuild\tscenario\tmetric\tvalue\tunit\tlimit\n')
    for key, value, limit, unit in rows:
        f.write('%s\tquiet\t%s\t%s\t%s\t%.1f\t%s\t%s\n' % (now.strftime('%Y-%m-%dT%H:%M'), build, phase,
                                                        key, value, unit, '' if limit <= 0 else '%g' % limit))
print('perf report: %s (%d metrics)' % (md, len(rows)))
