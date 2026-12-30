"""Build Bengaluru station profiles from the monthly reports cached by kspcb.py."""
import calendar
import json
import re
from pathlib import Path

import numpy as np
from pypdf import PdfReader

STATIONS = {
    "NIMHANS": (12.937575, 77.592486),
    "RVCE": (12.923097, 77.499583),
    "Domlur": (12.963572, 77.638272),
    "BTM": (12.908433, 77.586378),
    "Nisarga": (12.983483, 77.594486),
    "Parisara": (12.975606, 77.603439),
    "Yeshwanthpur": (13.018067, 77.557814),
    "Whitefield": (12.977353, 77.751439),
    "Peenya": (13.017856, 77.503181),
}


def extract(path):
    year, month = map(int, path.stem.split("-"))
    stamp = rf"{calendar.month_abbr[month]}[a-z]*\s*[- ]\s*{year}"
    triple = r"(\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?)"
    pattern = rf"{stamp}\s+(?:50|55|65|75)\s+{triple}\s+.*?\s+(?:40|45|55|70)\s+{triple}\s+.*?\s+(\d+)\s*days?"
    rows = {}
    previous = ""
    for line in PdfReader(path).pages[0].extract_text().splitlines():
        if not line.strip():
            continue
        match = re.search(pattern, line, re.I)
        if match:
            names = [name for name in STATIONS if name.lower() in previous.lower().replace(" ", "")]
            day, low, high, night, floor, peak, days = map(float, match.groups())
            if (len(names) == 1 and 20 <= days <= calendar.monthrange(year, month)[1]
                    and 0 < low <= day <= high and 0 < floor <= night <= peak):
                if names[0] in rows:
                    raise ValueError(f"Duplicate {path} {names[0]}")
                rows[names[0]] = [day, night]
        previous = line
    return rows


def dataset():
    months = {}
    for path in sorted(Path("tmp/pdfs").glob("????-??.pdf")):
        months[path.stem] = extract(path)
    return months


def features(station, month):
    phase = 2 * np.pi * month / 12
    return [float(name == station) for name in STATIONS] + [np.sin(phase), np.cos(phase)]


def forecast(name, last, date, coefficients):
    features_now = features(name, int(date[-2:]))
    return last + np.r_[features_now, (last - 60) / 10] @ coefficients


def train(data):
    dates = sorted(data)
    year, month = map(int, dates[-1].split("-"))
    end = year * 12 + month
    calendar_dates = [f"{index // 12:04}-{index % 12 + 1:02}" for index in range(2021 * 12 + 5, end + 3)]
    if dates != calendar_dates[:-3] or dates[-1] < "2026-10":
        raise ValueError("Expected uninterrupted monthly reports through at least October 2026")
    print("Station months", sum(map(len, data.values())))
    dates_used, inputs, targets, previous, states = [], [], [], [], []
    rng = np.random.default_rng(42)
    recurrent = rng.normal(size=(12, 12))
    recurrent *= .7 / max(abs(np.linalg.eigvals(recurrent)))
    weights = rng.normal(size=(2, 12))
    for name in STATIONS:
        state = np.zeros(12)
        last = None
        for date in dates:
            pair = data[date].get(name)
            if pair is None:
                state = np.zeros(12)
                last = None
                continue
            if last is not None:
                dates_used.append(date)
                inputs.append(features(name, int(date[-2:])))
                targets.append(pair)
                previous.append(last)
                states.append(state)
            last = pair
            state = np.tanh(state @ recurrent + (np.array(pair) - 60) @ weights / 10)
    dates_used = np.array(dates_used)
    targets = np.array(targets)
    inputs = np.array(inputs)
    previous = np.array(previous)
    designs = {"seasonal": inputs, "reservoir": np.column_stack([inputs, states]),
               "adjustment": np.column_stack([inputs, (previous - 60) / 10])}

    def fit(matrix, mask, penalty):
        train = matrix[mask]
        return np.linalg.solve(train.T @ train + penalty * np.eye(train.shape[1]),
                               train.T @ (targets[mask] - offset[mask]))

    def score(actual, predicted):
        return float(np.abs(actual - predicted).mean())

    training = dates_used < "2024-08"
    validation = (dates_used >= "2024-08") & (dates_used < "2025-08")
    test = (dates_used >= "2025-08") & (dates_used < "2026-08")
    final = (dates_used >= "2026-08") & (dates_used <= "2026-10")
    print("Train, validation, test pairs:", training.sum(), validation.sum(), test.sum())
    print("Persistence MAE:", score(targets[test], np.array(previous)[test]))
    for label, matrix in designs.items():
        offset = previous if label == "adjustment" else np.full_like(targets, 60)
        penalty = min([.1, 1, 5, 20, 50, 100, 500], key=lambda value: score(
            targets[validation], offset[validation] + matrix[validation] @ fit(matrix, training, value)))
        predicted = offset[test] + matrix[test] @ fit(matrix, training | validation, penalty)
        print(label, penalty, "test MAE", score(targets[test], predicted),
              "day/night", np.abs(targets[test] - predicted).mean(axis=0))
        if label == "adjustment":
            held_out = fit(matrix, dates_used < "2026-08", penalty)
            check = previous[final] + matrix[final] @ held_out
            print("Final pairs", final.sum(), "MAE", score(targets[final], check),
                  "persistence", score(targets[final], previous[final]))
            estimates = {name: np.array(pair) for name, pair in data["2026-07"].items()}
            for date in ["2026-08", "2026-09", "2026-10"]:
                estimates = {name: forecast(name, pair, date, held_out) for name, pair in estimates.items()}
                names = estimates.keys() & data[date].keys()
                print(date, "fixed July origin MAE", score(np.array([data[date][name] for name in names]),
                                                          np.array([estimates[name] for name in names])))
            coefficients = fit(matrix, np.ones(len(matrix), dtype=bool), penalty)
            profiles = {}
            for name, point in STATIONS.items():
                if name not in data[dates[-1]]:
                    continue
                last = np.array(data[dates[-1]][name])
                forecasts = {}
                for date in calendar_dates[-3:]:
                    last = forecast(name, last, date, coefficients)
                    forecasts[date] = last.round(1).tolist()
                profiles[name] = {"lat_lon": point, "forecast": forecasts}
            if not profiles:
                raise ValueError("No usable stations in last report")
            artifact = {"through": dates[-1], "coefficients": coefficients.tolist(), "stations": profiles}
            Path(__file__).with_name("bengaluru.json").write_text(json.dumps(artifact, indent=2) + "\n")


if __name__ == "__main__":
    train(dataset())
