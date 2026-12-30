"""Personalized routing costs, adapted from Funke & Storandt (2015)."""
from statistics import median

CRITERIA = ("aqi", "noise", "traffic")


def rank(routes, preferences):
    """Compare candidates using a shared scale per criterion, never health thresholds."""
    scales = {}
    for key in preferences:
        values = [entry["raw"][key] for entry in routes]
        # Zero median is common for traffic without delays.
        scales[key] = median(values) or max(values) or 1
    for entry in routes:
        terms = {key: entry["raw"][key] / scale / len(preferences)
                 for key, scale in scales.items()}
        entry["comparison"] = {
            "cost": sum(terms.values()), "contributions": terms,
            "estimates": entry["estimates"],
        }
        entry["recommendations"] = []
    routes.sort(key=lambda entry: entry["comparison"]["cost"])
    if len(routes) < 2:
        return
    for key, label in [("cost", "Best match"), ("time", "Fastest"),
                       ("aqi", "Lowest AQI × distance"), ("noise", "Lowest noise exposure"),
                       ("traffic", "Least delay")]:
        if key == "noise" and any("noise" in entry["estimates"] for entry in routes):
            continue
        values = [entry["comparison"]["cost"] if key == "cost" else entry["raw"][key]
                  for entry in routes]
        low = min(values)
        if low != max(values):
            for entry, value in zip(routes, values):
                if value == low:
                    entry["recommendations"].append(label)
