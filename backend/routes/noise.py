"""Noise inference boundary.

Deploy a saved Keras LSTM model at `ml_models/noise_lstm.keras`. The app continues to
return explainable, deterministic estimates before a model is trained; it never labels
the fallback as an LSTM prediction.
"""
from pathlib import Path
import json
from datetime import datetime, timedelta, timezone
from functools import lru_cache
from dataclasses import dataclass
import pickle
import numpy as np


@dataclass(frozen=True)
class NoiseResult:
    decibels: float
    model_version: str
    contributors: list[dict]
    summary: str
    inputs: dict | None = None


@lru_cache(maxsize=1)
def regional_model():
    path = Path(__file__).resolve().parents[1] / "ml" / "bengaluru.json"
    return json.loads(path.read_text()) if path.exists() else None


def regional_noise(coordinates, when=None):
    model = regional_model()
    if not model or len(coordinates) < 2:
        return None
    india = timezone(timedelta(hours=5, minutes=30))
    local = (when or datetime.now(india)).astimezone(india)
    month = local.strftime("%Y-%m")
    night = int(not 6 <= local.hour < 22)
    stations = model["stations"]
    if month not in next(iter(stations.values()))["forecast"]:
        return None
    points = np.asarray(coordinates, dtype=float)
    scale = np.array([108.5, 111.2])
    lengths = np.linalg.norm(np.diff(points, axis=0) * scale, axis=1)
    distance = np.r_[0, lengths.cumsum()]
    if distance[-1] == 0:
        return None
    samples = distance[-1] * (np.arange(100) + .5) / 100
    locations = np.column_stack([np.interp(samples, distance, axis) for axis in points.T])
    monitors = np.array([station["lat_lon"][::-1] for station in stations.values()])
    distances = np.linalg.norm((locations[:, None] - monitors) * scale, axis=2)
    covered = distances.min(axis=1) <= 2
    coverage = int(covered.sum())
    if coverage < 50:
        return None
    indices, counts = np.unique(distances[covered].argmin(axis=1), return_counts=True)
    names = [list(stations)[index] for index in indices]
    levels = np.array([stations[name]["forecast"][month][night] for name in names])
    level = 10 * np.log10(np.average(10 ** (levels / 10), weights=counts))
    period = "night" if night else "day"
    inputs = {"month": month, "period": period, "station_samples": dict(zip(names, counts.tolist())),
              "coverage_percent": coverage, "trained_through": model["through"]}
    summary = (f"Bengaluru {month} {period} forecast for {coverage}% of this route within 2 km "
               f"of {', '.join(names)}. Monthly ambient estimate, not a live reading.")
    return NoiseResult(round(float(level), 1), "blr-ridge-" + model["through"], [], summary, inputs)


class NoisePredictor:
    model_path = Path(__file__).resolve().parent.parent / "ml_models" / "noise_lstm.keras"
    scaler_path = Path(__file__).resolve().parent.parent / "ml_models" / "noise_scaler.pkl"
    background_path = Path(__file__).resolve().parent.parent / "ml_models" / "shap_background.npy"

    def predict(self, traffic: int, motorcycle_share: int, bus_share: int, speed_kph: int, rain_probability: int) -> NoiseResult:
        raw_features = np.array([[traffic, motorcycle_share, bus_share, speed_kph, rain_probability]])
        contributors = None
        if self.model_path.exists():
            from tensorflow import keras  # Optional production dependency.
            model = keras.models.load_model(self.model_path)
            if not self.scaler_path.exists():
                raise RuntimeError("Trained LSTM is missing its fitted noise_scaler.pkl artifact.")
            with self.scaler_path.open("rb") as file:
                scaled = pickle.load(file).transform(raw_features)
            window = int(model.input_shape[1] or 12)
            sequence = np.repeat(scaled[:, np.newaxis, :], window, axis=1)
            decibels = float(model.predict(sequence, verbose=0)[0][0])
            version = "lstm-v1"
            if self.background_path.exists():
                try:
                    from ml.explain import explain_lstm
                    contributors = explain_lstm(model, np.load(self.background_path), sequence)
                except (ImportError, ValueError):
                    # The LSTM output remains valid; serving can retry SHAP asynchronously.
                    contributors = None
        else:
            decibels = 48 + traffic * .22 + motorcycle_share * .13 + bus_share * .08 - speed_kph * .035 + rain_probability * .02
            version = "baseline-v1-demo"
        contributors = contributors or [
            {"feature": "Traffic density", "impact_db": round(traffic * .22, 1)},
            {"feature": "Motorcycle share", "impact_db": round(motorcycle_share * .13, 1)},
            {"feature": "Bus share", "impact_db": round(bus_share * .08, 1)},
            {"feature": "Average speed", "impact_db": round(-speed_kph * .035, 1)},
        ]
        positive = [c["feature"].lower() for c in contributors[:2] if c["impact_db"] > 1]
        summary = "This route is noisy because of " + " and ".join(positive) + "." if positive else "This route has relatively low predicted road noise."
        if version == "baseline-v1-demo":
            summary = "Demo noise estimate. No regional forecast available for this route and month."
        return NoiseResult(round(max(40, min(100, decibels)), 1), version, contributors, summary)
