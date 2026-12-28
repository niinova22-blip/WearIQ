"""Simulation gate: does a burst from the front and one from the side measure chest, waist
and hip as well as the filmed turn (engine C)?

Data: `TwoViewDataExport` (the photos) and `ScanDataExport` (the turn), written with the
same environment variables. Both engines are trained the same way on the same subject
mix: `train.py`'s ridge and an average of four one-hidden-layer networks (`Net`), on log
girth, the one with the lower validation MAE per level. They are compared on the
test-split subjects present in both test files, per level (a level a capture missed has
empty cells, and that subject is left out of that level for both engines).

Gate: for each level, two-view MAE - engine C MAE <= 0.3 cm on the `normal` and
`unseen` sets. Other sets are reported only.

`--export` writes the two-view networks where the app reads them
(WearIQKit/Sources/BodyMeasurementEngine/Resources/TwoViewGirths.bin; the format is at
`TwoViewGirthModel.models`). Train those on imperfect aim and leaning people:
docs/SCAN_TRAINING.md section 12.

Usage: python scripts/scan_training/train_two_view.py --train two.csv [...]
           --turn-train turn.csv [...] --test normal=two.csv:turn.csv [...]
       python scripts/scan_training/train_two_view.py --selftest
"""
import os

# One core per network; the networks train side by side.
os.environ.setdefault("OPENBLAS_NUM_THREADS", "1")

import argparse
import csv
import math
import struct
import sys
from concurrent.futures import ProcessPoolExecutor

import numpy as np

from train import LEVELS, ROOT, Ridge, stats

LIMIT_CM = 0.3
GATE_SETS = ("normal", "unseen")
NETWORKS = 4
RESOURCE = ROOT / "WearIQKit/Sources/BodyMeasurementEngine/Resources/TwoViewGirths.bin"


def gate(diffs):
    """`diffs[set][level]` is two-view MAE - engine C MAE in cm, for every set reported."""
    return all(d <= LIMIT_CM for s in GATE_SETS for d in diffs[s].values())


class Table:
    """One or more exported CSVs of one engine: subjects, splits, labels and the features
    per level (f_<level>_<i>), as numbers."""

    def __init__(self, paths, only=None, features=None):
        subject, split, labels, feats = [], [], [], []
        for path in paths:
            with open(path, encoding="utf-8", newline="") as file:
                rows = csv.reader(file)
                head = {c: i for i, c in enumerate(next(rows))}
                y = [head[f"mesh_{level}"] for level in LEVELS]
                x = [[head[c] for c in head if c.startswith(f"f_{level}_")][:features] for level in LEVELS]
                flat = [i for cols in x for i in cols]
                for r in rows:
                    if only and r[head["split"]] != only:
                        continue
                    subject.append(r[head["subject"]])
                    split.append(r[head["split"]])
                    labels.append([float(r[i] or "nan") for i in y])
                    feats.append(np.array([r[i] or "nan" for i in flat], dtype=np.float32))
        self.subject, self.split, self.y = np.array(subject), np.array(split), np.array(labels)
        n, X = len(x[0]), np.array(feats)
        self.X = [X[:, n * k:n * (k + 1)] for k in range(len(LEVELS))]
        for s in ("train", "val", "test"):
            inside = set(self.subject[self.split == s])
            assert not inside & set(self.subject[self.split != s]), f"a {s} subject is in another split"

    def usable(self, k):
        return np.isfinite(self.X[k]).all(1) & (self.y[:, k] > 0)


class Net:
    """One hidden layer of tanh units, Adam, the learning rate falling to nothing."""

    def __init__(self, seed=0, hidden=96, epochs=60, lr=3e-3, l2=1e-4, batch=256):
        self.seed, self.hidden, self.epochs, self.lr, self.l2, self.batch = seed, hidden, epochs, lr, l2, batch

    def fit(self, X, y):
        rng = np.random.default_rng(self.seed)
        self.mu, self.sd = X.mean(0), X.std(0) + 1e-9
        self.ym, self.ys = float(y.mean()), float(y.std()) + 1e-9
        Z = ((X - self.mu) / self.sd).astype(np.float32)
        t = ((y - self.ym) / self.ys).astype(np.float32)
        n, d = Z.shape
        p = [rng.normal(0, 1 / math.sqrt(d), (d, self.hidden)).astype(np.float32), np.zeros(self.hidden, np.float32),
             rng.normal(0, 1 / math.sqrt(self.hidden), self.hidden).astype(np.float32), np.zeros(1, np.float32)]
        m, v = [np.zeros_like(a) for a in p], [np.zeros_like(a) for a in p]
        steps, k = self.epochs * math.ceil(n / self.batch), 0
        for _ in range(self.epochs):
            order = rng.permutation(n)
            for s in range(0, n, self.batch):
                x, tt = Z[order[s:s + self.batch]], t[order[s:s + self.batch]]
                h = np.tanh(x @ p[0] + p[1])
                g = 2 * (h @ p[2] + p[3] - tt) / len(x)
                gh = np.outer(g, p[2]) * (1 - h * h)
                grads = [x.T @ gh + self.l2 * p[0], gh.sum(0), h.T @ g + self.l2 * p[2], g.sum(keepdims=True)]
                k += 1
                lr = self.lr * 0.5 * (1 + math.cos(math.pi * k / steps)) / (1 - 0.9 ** k)
                fix = 1 - 0.999 ** k
                for a, b, c, q in zip(p, m, v, grads):
                    b += 0.1 * (q - b)
                    c += 0.001 * (q * q - c)
                    a -= np.float32(lr) * b / (np.sqrt(c / fix) + 1e-8)
        self.p = p
        return self

    def predict(self, X):
        Z = ((X - self.mu) / self.sd).astype(np.float32)
        return (np.tanh(Z @ self.p[0] + self.p[1]) @ self.p[2] + self.p[3]).astype(float) * self.ys + self.ym


def fit_net(seed, X, y):
    return Net(seed).fit(X, y)


class Average:
    def __init__(self, models):
        self.models = models

    def predict(self, X):
        return np.mean([m.predict(X) for m in self.models], 0)


def train(table, k):
    ok = table.usable(k)
    tr, va = ok & (table.split == "train"), ok & (table.split == "val")
    X, y, Xv, yv = table.X[k][tr], np.log(table.y[tr, k]), table.X[k][va], table.y[va, k]

    def mae(m):
        return float(np.abs(np.exp(m.predict(Xv)) - yv).mean())

    ridge = min((Ridge().fit(X.astype(float), y, lam) for lam in (0.1, 1, 10, 100, 1000)), key=mae)
    with ProcessPoolExecutor(NETWORKS) as pool:
        nets = Average(list(pool.map(fit_net, range(NETWORKS), [X] * NETWORKS, [y] * NETWORKS)))
    kind, model = ("ridge", ridge) if mae(ridge) <= mae(nets) else ("nets", nets)
    return kind, model, mae(model), int(tr.sum()), int(va.sum())


def export(table, models):
    """The chosen networks per level, with the spread the app states: twice the validation
    RMSE, for the gap between simulated and real people."""
    n, hidden = table.X[0].shape[1], models[0][1].models[0].hidden
    out = [b"TWOV", struct.pack("<5I", 1, n, hidden, NETWORKS, len(LEVELS))]
    for k, (kind, model, *_) in enumerate(models):
        assert kind == "nets", f"{LEVELS[k]}: only networks can be exported"
        ok = table.usable(k)
        X, va = table.X[k][ok & (table.split == "train")], ok & (table.split == "val")
        rmse = stats(np.exp(model.predict(table.X[k][va])) - table.y[va, k])["rmse"]
        first = model.models[0]
        parts = [[2 * rmse, first.ym, first.ys], first.mu, first.sd, X.min(0), X.max(0)]
        for net in model.models:
            parts += [net.p[0].T, net.p[1], net.p[2], net.p[3]]
        out += [np.asarray(a, dtype="<f4").tobytes() for a in parts]
        print(f"{LEVELS[k]}: validation RMSE {rmse:.2f}, stated {2 * rmse:.2f}")
    RESOURCE.parent.mkdir(exist_ok=True)
    RESOURCE.write_bytes(b"".join(out))
    print("wrote", RESOURCE)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--train", nargs="+", required=True)
    ap.add_argument("--turn-train", nargs="+", required=True)
    ap.add_argument("--test", nargs="+", required=True, metavar="name=two.csv:turn.csv")
    ap.add_argument("--features", type=int, help="only the first so many two-view features: "
                    "103 leaves out the pictures taken while turning")
    ap.add_argument("--export", action="store_true", help="write the two-view networks into the app")
    a = ap.parse_args()

    two, turn = Table(a.train, features=a.features), Table(a.turn_train)
    fitted = {s for t in (two, turn) for s in t.subject[t.split != "test"]}
    tests = {}
    for spec in a.test:
        name, paths = spec.split("=", 1)
        pair = [Table([p], only="test", features=f) for p, f in zip(split_pair(paths), (a.features, None))]
        for t in pair:
            assert len(t.subject) == len(set(t.subject)), f"{name}: a test subject has two rows"
            leaked = set(t.subject) & fitted
            if leaked:
                sys.exit(f"error: {name}: {len(leaked)} test subjects appear in a training file")
        tests[name] = pair
    missing = [s for s in GATE_SETS if s not in tests]
    if missing:
        sys.exit(f"error: the gate needs test sets {missing}")

    diffs, exported = {name: {} for name in tests}, []
    for k, level in enumerate(LEVELS):
        models = [train(t, k) for t in (two, turn)]
        exported.append(models[0])
        for label, (kind, _, val, ntr, nva) in zip(("two-view", "engine C"), models):
            print(f"{level:5s} {label:8s} {kind:5s} train {ntr} val {nva} val MAE {val:.3f}", flush=True)
        for name, pair in tests.items():
            seen = [{s: i for i, s in enumerate(t.subject) if ok[i]} for t, ok in ((t, t.usable(k)) for t in pair)]
            both = sorted(set(seen[0]) & set(seen[1]))
            assert both, f"{name} {level}: no common subjects"
            errors = []
            for t, index, (_, model, *_) in zip(pair, seen, models):
                i = [index[s] for s in both]
                errors.append((np.exp(model.predict(t.X[k][i])) - t.y[i, k], t.y[i, k]))
            assert np.allclose(errors[0][1], errors[1][1], atol=0.002), f"{name} {level}: labels differ"
            e2, ec = stats(errors[0][0]), stats(errors[1][0])
            diffs[name][level] = e2["mae"] - ec["mae"]
            # The same people under both engines: the spread of the paired difference.
            se = float((np.abs(errors[0][0]) - np.abs(errors[1][0])).std() / math.sqrt(len(both)))
            print(f"      {name:14s} n={len(both):4d} (two-view file {len(seen[0])}, turn file {len(seen[1])})"
                  f"  two-view MAE {e2['mae']:.2f} bias {e2['bias']:+.2f} p95 {e2['p95']:.2f}"
                  f"  | C MAE {ec['mae']:.2f} bias {ec['bias']:+.2f} p95 {ec['p95']:.2f}"
                  f"  | diff {diffs[name][level]:+.3f} (SE {se:.3f})", flush=True)
    print("GATE: PASS" if gate(diffs) else "GATE: FAIL")
    if a.export:
        if a.features:
            sys.exit("error: the app's model takes every feature")
        export(two, exported)


def split_pair(paths):
    """`two.csv:turn.csv` when the paths carry drive letters: split at the colon after .csv."""
    i = paths.lower().index(".csv:") + 4
    return paths[:i], paths[i + 1:]


def selftest():
    # A curved target no line fits: the network learns it.
    X = np.random.default_rng(1).normal(size=(4000, 3)).astype(np.float32)
    y = X[:, 0] + X[:, 1] ** 2
    assert np.abs(Net(epochs=200, hidden=24).fit(X[:3000], y[:3000]).predict(X[3000:]) - y[3000:]).mean() < 0.1
    assert gate({"normal": {"chest": 0.3}, "unseen": {"chest": 0.31}}) is False
    assert gate({"normal": {"chest": -0.5}, "unseen": {"chest": 0.3}}) is True
    print("selftest ok")


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        selftest()
    else:
        main()
