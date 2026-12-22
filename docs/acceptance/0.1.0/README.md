# 0.1.0: the hub and the engine compare two reports

Acceptance of the slice on a real model: 12 turns of the product in Compose, each with a new
engine and a new session, scored blindly by [`scripts/i1_judge.py`](../../../scripts/i1_judge.py)
against the [thresholds](../g0/i1-thresholds.yaml) signed by the owner. The frozen reports are the
[synthetic pair](../g0/synthetic-pair/README.md); the sealed answer stays outside the repository.

Result: [report.md](report.md), counters in [trial-results.yaml](trial-results.yaml).

```sh
export BYTEPLUS_API_KEY=<key>   # costs money
python3 test/scenarios/compare_reports/trials.py --trials 12 --out <empty dir>
G0_BANK=<bank dir> python3 scripts/i1_judge.py --self-test
G0_BANK=<bank dir> python3 scripts/i1_judge.py --trials <that dir> --out docs/acceptance/0.1.0
```

What CI checks on every change, with a stand-in provider, is the
[scenario](../../../test/scenarios/compare_reports/run.py): every delta, the aggregate and each
citation, the white list, a refused wrong citation, one answer, every debit explained, no
transaction open during a model request. It was seen to fail with the check of citations switched
off and with the white list removed.

The report of the earlier prototype of this comparison is in the history of this directory, at
commit `1b2283f`.
