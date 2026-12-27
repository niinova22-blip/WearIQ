"""Simulation gate: does a front + side photo measure chest, waist and hip as well as
the filmed turn (engine C)?

Data: `TwoViewDataExport` (two photos) and `ScanDataExport` (the turn). Both engines are
trained the same way (`train.py`'s ridge and MLP on log girth, the one with the lower
validation MAE per level) on the same subject mix, and compared on the test-split
subjects present in both test files, per level (a level a capture missed has empty
cells, and that subject is left out of that level for both engines).

Gate: for each level, two-view MAE - engine C MAE <= 0.3 cm on the `normal` and
`unseen` sets. Other sets are reported only. No weights are exported.

Usage: python scripts/scan_training/train_two_view.py --train two.csv [...]
           --turn-train turn.csv [...] --test normal=two.csv:turn.csv [...]
       python scripts/scan_training/train_two_view.py --selftest
"""
import argparse
import math
import sys

import numpy as np

from train import LEVELS, MLP, Ridge, features, load, num, stats

FEATURES = 28
LIMIT_CM = 0.3
GATE_SETS = ("normal", "unseen")


def gate(diffs):
    """`diffs[set][level]` is two-view MAE - engine C MAE in cm, for every set reported."""
    return all(d <= LIMIT_CM for s in GATE_SETS for d in diffs[s].values())


def two_view_features(r, level):
    f = [num(r.get(f"f_{level}_{i}", "")) for i in range(FEATURES)]
    return None if any(math.isnan(v) for v in f) else f


def usable(rows, level, fn):
    """subject-keyed (features, label) pairs of the rows that have both for this level."""
    out = []
    for r in rows:
        f, t = fn(r, level), num(r[f"mesh_{level}"])
        if f is not None and t > 0:
            out.append((r["subject"], f, t))
    return out


def train(rows, level, fn):
    def split(name):
        u = usable([r for r in rows if r["split"] == name], level, fn)
        return np.array([f for _, f, _ in u]), np.array([t for _, _, t in u])

    (Xtr, ytr), (Xva, yva) = split("train"), split("val")
    lt, lv = np.log(ytr), np.log(yva)

    def mae(m):
        return float(np.abs(np.exp(m.predict(Xva)) - yva).mean())

    ridge = min((Ridge().fit(Xtr, lt, lam) for lam in (0.1, 1, 10, 100, 1000)), key=mae)
    mlp = MLP().fit(Xtr, lt, Xv=Xva, yv=lv)
    kind, model = ("ridge", ridge) if mae(ridge) <= mae(mlp) else ("mlp", mlp)
    return kind, model, mae(model), len(ytr), len(yva)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--train", nargs="+", required=True)
    ap.add_argument("--turn-train", nargs="+", required=True)
    ap.add_argument("--test", nargs="+", required=True, metavar="name=two.csv:turn.csv")
    a = ap.parse_args()

    two_rows = [r for p in a.train for r in load(p)]
    turn_rows = [r for p in a.turn_train for r in load(p)]
    fitted = {r["subject"] for r in two_rows + turn_rows if r["split"] in ("train", "val")}

    tests = {}
    for spec in a.test:
        name, paths = spec.split("=", 1)
        two_path, turn_path = split_pair(paths)
        pair = [[r for r in load(p) if r["split"] == "test"] for p in (two_path, turn_path)]
        for rows in pair:
            ids = [r["subject"] for r in rows]
            assert len(ids) == len(set(ids)), f"{name}: a test subject has two rows"
            leaked = set(ids) & fitted
            if leaked:
                sys.exit(f"error: {name}: {len(leaked)} test subjects appear in a training file")
        tests[name] = pair
    missing = [s for s in GATE_SETS if s not in tests]
    if missing:
        sys.exit(f"error: the gate needs test sets {missing}")

    diffs = {name: {} for name in tests}
    for level in LEVELS:
        two = train(two_rows, level, two_view_features)
        turn = train(turn_rows, level, features)
        for label, (kind, _, val, ntr, nva) in (("two-view", two), ("engine C", turn)):
            print(f"{level:5s} {label:8s} {kind:5s} train {ntr} val {nva} val MAE {val:.3f}")
        for name, (two_test, turn_test) in tests.items():
            x2 = {s: (f, t) for s, f, t in usable(two_test, level, two_view_features)}
            xc = {s: (f, t) for s, f, t in usable(turn_test, level, features)}
            both = sorted(set(x2) & set(xc))
            assert both, f"{name} {level}: no common subjects"
            truth = np.array([x2[s][1] for s in both])
            assert np.allclose(truth, [xc[s][1] for s in both], atol=0.002), f"{name} {level}: labels differ"
            e2 = stats(np.exp(two[1].predict(np.array([x2[s][0] for s in both]))) - truth)
            ec = stats(np.exp(turn[1].predict(np.array([xc[s][0] for s in both]))) - truth)
            diffs[name][level] = e2["mae"] - ec["mae"]
            print(f"      {name:14s} n={len(both):4d} (two-view file {len(x2)}, turn file {len(xc)})"
                  f"  two-view MAE {e2['mae']:.2f} bias {e2['bias']:+.2f} p95 {e2['p95']:.2f}"
                  f"  | C MAE {ec['mae']:.2f} bias {ec['bias']:+.2f} p95 {ec['p95']:.2f}"
                  f"  | diff {diffs[name][level]:+.3f}")
    print("GATE: PASS" if gate(diffs) else "GATE: FAIL")


def split_pair(paths):
    """`two.csv:turn.csv` when the paths carry drive letters: split at the colon after .csv."""
    i = paths.lower().index(".csv:") + 4
    return paths[:i], paths[i + 1:]


def selftest():
    assert gate({"normal": {"chest": 0.3}, "unseen": {"chest": 0.31}}) is False
    assert gate({"normal": {"chest": -0.5}, "unseen": {"chest": 0.3}}) is True
    print("selftest ok")


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        selftest()
    else:
        main()
