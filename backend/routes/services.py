from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, dataclass, replace
from statistics import mean
from .preferences import CRITERIA, rank
from functools import lru_cache
import hashlib
from math import cos, hypot, radians, log10
from time import monotonic, sleep
import random
import re
from typing import Any

import requests
from django.conf import settings
from django.contrib.gis.geos import LineString, Point
from django.db import transaction

from .models import EnvironmentalReading, NoisePrediction, Route, RouteScore, RouteSearch, SHAPExplanation
from .noise import NoisePredictor, regional_noise
from .risk import calculate_risk

KNOWN_LOCATIONS = {
    "bengaluru": (77.5946, 12.9716), "bangalore": (77.5946, 12.9716),
    "indiranagar": (77.6408, 12.9784), "koramangala": (77.6245, 12.9352),
    "delhi": (77.1025, 28.7041), "mumbai": (72.8777, 19.0760),
    "chennai": (80.2707, 13.0827), "hyderabad": (78.4867, 17.3850),
}


@dataclass(frozen=True)
class Candidate:
    name: str
    coordinates: list[list[float]]
    distance_km: float
    duration_minutes: int
    road_segments: list[str]


class LocationNotFoundError(ValueError):
    pass


@lru_cache(maxsize=512)
def geocode_location(label: str) -> tuple[float, float] | None:
    try:
        response = requests.get(
            f"{settings.GEOCODER_BASE_URL.rstrip('/')}/search",
            params={"q": label, "format": "jsonv2", "limit": 1},
            headers={"User-Agent": settings.GEOCODER_USER_AGENT},
            timeout=7,
        )
        response.raise_for_status()
        results = response.json()
        if not results:
            return None
        lat = float(results[0]["lat"])
        lon = float(results[0]["lon"])
        if -90 <= lat <= 90 and -180 <= lon <= 180:
            return lon, lat
    except (requests.RequestException, KeyError, TypeError, ValueError):
        return None
    return None


def resolve_location(label: str) -> tuple[float, float]:
    normalized = label.casefold().strip()
    if normalized in KNOWN_LOCATIONS:
        return KNOWN_LOCATIONS[normalized]
    match = re.fullmatch(r"\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*", label)
    if match:
        lat, lon = map(float, match.groups())
        if -90 <= lat <= 90 and -180 <= lon <= 180:
            return lon, lat
    location = geocode_location(label.strip())
    if location:
        return location
    raise LocationNotFoundError(f"Could not find the location: {label}.")


class RoutingUnavailable(Exception):
    pass


def _request_routes(points, timeout):
    path = ";".join(f"{lon},{lat}" for lon, lat in points)
    url = f"{settings.OSRM_BASE_URL.rstrip('/')}/route/v1/driving/{path}"
    response = requests.get(url, params={
        "alternatives": "true" if len(points) == 2 else "false",
        "overview": "full", "geometries": "geojson", "steps": "true",
    }, timeout=timeout)
    response.raise_for_status()
    return response.json().get("routes", [])


def _waypoints(origin, destination):
    # Offset the trip midpoint to either side in a local kilometre projection.
    x, y = origin
    lon, lat = destination
    scale = cos(radians((y + lat) / 2))
    if scale < .05 or abs(lon - x) > 180:
        return
    dx, dy = (lon - x) * scale, lat - y
    span = hypot(dx, dy)
    if span * 111 < 1:
        return
    offset = min(.14 * span, 20 / 111)
    for side in (1, -1):
        yield (round((x + lon) / 2 - side * offset * dy / span / scale, 6),
               round((y + lat) / 2 + side * offset * dx / span, 6))


def _edges(coords):
    # Full OSRM geometry preserves shared road edges even across via points.
    edges = {}
    length = 0
    for a, b in zip(coords, coords[1:]):
        distance = hypot((a[0] - b[0]) * cos(radians(a[1])), a[1] - b[1])
        edges[tuple(sorted((tuple(a), tuple(b))))] = distance
        length += distance
    return edges, length


def generate_osrm_routes(origin: tuple[float, float], destination: tuple[float, float]) -> list[Candidate]:
    candidates, paths = [], []
    baseline = None
    start = monotonic()
    try:
        direct = _request_routes([origin, destination], 7)
    except (requests.RequestException, ValueError, AttributeError) as exc:
        raise RoutingUnavailable("Routing service unavailable. Please try again.") from exc

    def consider(item):
        nonlocal baseline
        try:
            coords = item["geometry"]["coordinates"]
            distance, duration = item["distance"], item["duration"]
            if len(coords) < 2 or distance <= 0 or duration <= 0:
                return
            if baseline and (distance > baseline[0] * 1.5 or duration > baseline[1] * 1.6):
                return
            edges, length = _edges(coords)
            unique = sum(edges.values())
            if not unique or unique < .96 * length:
                return
            for previous, size in paths:
                shared = sum(edges[key] for key in edges.keys() & previous.keys())
                if shared >= .85 * min(size, unique):
                    return
            segments = [step.get("name") or step.get("ref") or "road"
                        for leg in item.get("legs", []) for step in leg.get("steps", [])]
            name = f"Route {chr(65 + len(candidates))}"
            candidates.append(Candidate(name, coords, round(distance / 1000, 1),
                                        max(1, round(duration / 60)), segments[:50]))
            paths.append((edges, unique))
            if baseline is None:
                baseline = distance, duration
        except (KeyError, IndexError, TypeError, AttributeError, ValueError):
            return

    for item in direct or []:
        consider(item)
        if len(candidates) == 3:
            return candidates
    if not candidates:
        raise RoutingUnavailable("No driving route found between these locations.")

    # Limit extra requests and retain valid routes if a probe fails.
    last_request = start
    for via in _waypoints(origin, destination):
        if len(candidates) >= 3:
            break
        sleep(max(0, last_request + 1 - monotonic()))
        last_request = monotonic()
        remaining = start + 10 - last_request
        if remaining < .5:
            break
        try:
            for item in _request_routes([origin, via, destination], min(4, remaining))[:1]:
                consider(item)
        except (requests.RequestException, ValueError, AttributeError, TypeError):
            break
    return candidates


def generate_routes(origin: tuple[float, float], destination: tuple[float, float]) -> list[Candidate]:
    tomtom_candidates = generate_tomtom_routes(origin, destination)
    if len(tomtom_candidates) >= 2:
        return tomtom_candidates
    try:
        alternatives = generate_osrm_routes(origin, destination)
    except RoutingUnavailable:
        if tomtom_candidates:
            return tomtom_candidates
        raise
    return alternatives if len(alternatives) > len(tomtom_candidates) else tomtom_candidates


def generate_tomtom_routes(origin: tuple[float, float], destination: tuple[float, float]) -> list[Candidate]:
    if not settings.TRAFFIC_API_KEY:
        return []
    try:
        locations = f"{origin[1]},{origin[0]}:{destination[1]},{destination[0]}"
        response = requests.get(
            f"https://api.tomtom.com/routing/1/calculateRoute/{locations}/json",
            params={
                "key": settings.TRAFFIC_API_KEY,
                "traffic": "true",
                "travelMode": "car",
                "routeType": "fastest",
                "maxAlternatives": 2,
            },
            timeout=25,
        )
        response.raise_for_status()
        candidates = []
        for index, route in enumerate(response.json().get("routes", [])[:3]):
            points = [
                [point["longitude"], point["latitude"]]
                for leg in route.get("legs", [])
                for point in leg.get("points", [])
            ]
            summary = route["summary"]
            if len(points) >= 2:
                candidates.append(Candidate(
                    f"Route {chr(65 + index)}",
                    points,
                    round(summary["lengthInMeters"] / 1000, 1),
                    max(1, round(summary["travelTimeInSeconds"] / 60)),
                    ["road"],
                ))
        return candidates
    except (requests.RequestException, ValueError, KeyError, TypeError):
        return []


def demo_metrics(candidate: Candidate, index: int) -> dict[str, Any]:
    seed = int(hashlib.sha256(f"{candidate.name}:{candidate.distance_km}:{index}".encode()).hexdigest()[:8], 16)
    rng = random.Random(seed)
    traffic = min(96, rng.randint(12, 85))
    aqi = min(220, rng.randint(35, 130))
    rain = rng.randint(5, 55)
    return {
        "source": "demo", "aqi_average": aqi, "aqi_maximum": aqi + rng.randint(5, 25),
        "traffic_score": traffic, "traffic_level": "Low" if traffic < 35 else "Moderate" if traffic < 60 else "Heavy" if traffic < 80 else "Severe",
        "traffic_delay_minutes": round(candidate.duration_minutes * traffic / 230),
        "temperature_c": round(23 + rng.random() * 10, 1), "humidity_percent": rng.randint(45, 82),
        "wind_speed_kph": round(5 + rng.random() * 18, 1), "rain_probability": rain,
        "weather_description": "light rain" if rain > 45 else "partly cloudy" if rain > 20 else "clear",
        "weather_impact_score": min(100, round(rain * .8 + rng.randint(0, 10))),
        "motorcycle_share": rng.randint(18, 42), "bus_share": rng.randint(4, 18), "speed_kph": max(12, 58 - traffic // 2),
    }


def enrich_with_weather(metrics: dict[str, Any], point: tuple[float, float]) -> dict[str, Any]:
    if not settings.OPENWEATHER_API_KEY:
        return metrics
    try:
        response = requests.get("https://api.openweathermap.org/data/2.5/weather", params={"lat": point[1], "lon": point[0], "appid": settings.OPENWEATHER_API_KEY, "units": "metric"}, timeout=2)
        response.raise_for_status()
        data = response.json()
        metrics.update({"source": "openweathermap", "temperature_c": data["main"]["temp"], "humidity_percent": data["main"]["humidity"], "wind_speed_kph": round(data["wind"].get("speed", 0) * 3.6, 1), "weather_description": data["weather"][0]["description"]})
    except (requests.RequestException, KeyError, IndexError, ValueError):
        pass
    return metrics


def enrich_with_aqi(metrics: dict[str, Any], point: tuple[float, float]) -> dict[str, Any]:
    """Use WAQI when configured; retain traceable demo values when it is unavailable."""
    if not settings.WAQI_TOKEN:
        return metrics
    try:
        response = requests.get(f"https://api.waqi.info/feed/geo:{point[1]};{point[0]}/", params={"token": settings.WAQI_TOKEN}, timeout=2)
        response.raise_for_status()
        data = response.json()
        if data.get("status") == "ok" and isinstance(data.get("data", {}).get("aqi"), (int, float)):
            aqi = round(data["data"]["aqi"])
            if aqi < 0:
                return metrics
            metrics["live_aqi"] = True
            metrics.update({"source": "waqi", "aqi_average": aqi, "aqi_maximum": aqi})
    except (requests.RequestException, KeyError, TypeError, ValueError):
        pass
    return metrics


def enrich_with_traffic(metrics: dict[str, Any], point: tuple[float, float]) -> dict[str, Any]:
    """TomTom Flow Segment Data adapter. The API key is never exposed to Flutter."""
    if not settings.TRAFFIC_API_KEY:
        return metrics
    try:
        response = requests.get("https://api.tomtom.com/traffic/services/4/flowSegmentData/absolute/10/json", params={"key": settings.TRAFFIC_API_KEY, "point": f"{point[1]},{point[0]}"}, timeout=2)
        response.raise_for_status()
        flow = response.json()["flowSegmentData"]
        current, free = flow["currentSpeed"], flow["freeFlowSpeed"]
        if current <= 0 or free <= 0:
            return metrics
        ratio = current / free
        metrics["delay_per_km"] = 60 * max(0, 1 / current - 1 / free)
        score = round(max(0, min(100, 100 - ratio * 100)))
        level = "Low" if score < 35 else "Moderate" if score < 60 else "Heavy" if score < 80 else "Severe"
        metrics.update({"source": "tomtom", "traffic_score": score, "traffic_level": level, "speed_kph": round(flow["currentSpeed"])})
    except (requests.RequestException, KeyError, TypeError, ValueError, ZeroDivisionError):
        pass
    return metrics


def aqi_category(aqi: int) -> str:
    if aqi <= 50: return "Good"
    if aqi <= 100: return "Moderate"
    if aqi <= 150: return "Unhealthy"
    if aqi <= 200: return "Very Unhealthy"
    return "Hazardous"


def _samples(candidate):
    # Midpoints of three equal-distance sections along the road geometry.
    line = LineString(*candidate.coordinates, srid=4326)
    line.transform(3857)
    for fraction in (1/6, 1/2, 5/6):
        point = line.interpolate_normalized(fraction)
        point.transform(4326)
        yield point.coords


def _measure(job):
    candidate, index, point = job
    metrics = demo_metrics(candidate, index)
    enrich_with_aqi(metrics, point)
    enrich_with_traffic(metrics, point)
    if index == 1:
        enrich_with_weather(metrics, point)
    return metrics


def build_recommendations(source_label: str, destination_label: str, preferences=CRITERIA) -> dict[str, Any]:
    origin, destination = resolve_location(source_label), resolve_location(destination_label)
    candidates = generate_routes(origin, destination)
    jobs = [(route, i, point) for route in candidates for i, point in enumerate(_samples(route))]
    with ThreadPoolExecutor(max_workers=6) as pool:
        readings = iter(list(pool.map(_measure, jobs)))
    predictor = NoisePredictor()
    ranked = []
    for candidate in candidates:
        samples = [next(readings) for _ in range(3)]
        metrics = samples[1].copy()
        estimates = []
        if not all(m.get("live_aqi") for m in samples):
            estimates.append("aqi")
        if not all("delay_per_km" in m for m in samples):
            estimates.append("traffic")
        if metrics["source"] != "openweathermap":
            estimates.append("weather")
        distance = candidate.distance_km
        minutes = candidate.duration_minutes
        delay = mean(m["delay_per_km"] * distance if "delay_per_km" in m
                     else m["traffic_delay_minutes"] for m in samples)
        noise = regional_noise(candidate.coordinates)
        if noise is not None:
            energy = 10 ** (noise.decibels / 10)
        else:
            estimates.append("noise")
            predictions = [
                predictor.predict(m["traffic_score"], m["motorcycle_share"], m["bus_share"],
                                  m["speed_kph"], m["rain_probability"])
                for m in samples
            ]
            # Equal section durations approximate travel times without segment timings.
            energy = mean(10 ** (n.decibels / 10) for n in predictions)
            noise = replace(predictions[1], decibels=round(10 * log10(energy), 1),
                            summary="No regional forecast available. Estimated from three sections "
                                    "using simulated inputs.")
        air = mean(m["aqi_average"] for m in samples)
        traffic = round(mean(m["traffic_score"] for m in samples))
        metrics.update(aqi_average=round(air), aqi_maximum=max(m["aqi_average"] for m in samples),
                       traffic_score=traffic, traffic_delay_minutes=round(delay),
                       traffic_level="Low" if traffic < 35 else "Moderate" if traffic < 60 else "Heavy" if traffic < 80 else "Severe",
                       source="providers" if not estimates else "demo" if len(estimates) == 4 else "mixed-demo")
        # Retained for old API consumers only. Never used for personalized ordering.
        risk = calculate_risk(round(air), noise.decibels, traffic, metrics["weather_impact_score"])
        ranked.append({"route": candidate, "metrics": metrics, "noise": noise, "risk": risk,
                       "estimates": estimates,
                       "raw": {"aqi": air * distance, "noise": energy * minutes,
                               "traffic": delay, "time": minutes}})
    rank(ranked, preferences)
    return {"source": {"label": source_label, "coordinates": [origin[1], origin[0]]}, "destination": {"label": destination_label, "coordinates": [destination[1], destination[0]]}, "routes": ranked, "preferences": list(preferences)}


@transaction.atomic
def persist_recommendations(result: dict[str, Any], user=None) -> list[dict[str, Any]]:
    source = result["source"]
    destination = result["destination"]
    source_lon, source_lat = source["coordinates"][1], source["coordinates"][0]
    destination_lon, destination_lat = destination["coordinates"][1], destination["coordinates"][0]
    search = RouteSearch.objects.create(user=user, preferences=result["preferences"], source_label=source["label"], destination_label=destination["label"], source=Point(source_lon, source_lat), destination=Point(destination_lon, destination_lat))
    serialized = []
    for item in result["routes"]:
        candidate, metrics, noise, risk = item["route"], item["metrics"], item["noise"], item["risk"]
        route = Route.objects.create(search=search, name=candidate.name, geometry=LineString(*candidate.coordinates), distance_km=candidate.distance_km, duration_minutes=candidate.duration_minutes, road_segments=candidate.road_segments)
        EnvironmentalReading.objects.create(route=route, provider=metrics["source"], aqi_average=metrics["aqi_average"], aqi_maximum=metrics["aqi_maximum"], traffic_score=metrics["traffic_score"], traffic_level=metrics["traffic_level"], traffic_delay_minutes=metrics["traffic_delay_minutes"], temperature_c=metrics["temperature_c"], humidity_percent=metrics["humidity_percent"], wind_speed_kph=metrics["wind_speed_kph"], rain_probability=metrics["rain_probability"], weather_description=metrics["weather_description"], weather_impact_score=metrics["weather_impact_score"])
        prediction = NoisePrediction.objects.create(route=route, model_version=noise.model_version, predicted_db=noise.decibels, input_features=noise.inputs or {key: metrics[key] for key in ("traffic_score", "motorcycle_share", "bus_share", "speed_kph", "rain_probability")})
        SHAPExplanation.objects.create(prediction=prediction, contributors=noise.contributors, user_summary=noise.summary)
        RouteScore.objects.create(route=route, aqi_score=risk.aqi, noise_score=risk.noise, traffic_score=risk.traffic, weather_score=risk.weather, environmental_risk_score=risk.total, category=risk.category, comparison=item["comparison"], is_recommended="Best match" in item["recommendations"])
        serialized.append({"comparison": item["comparison"], "id": str(route.id), "name": candidate.name, "coordinates": candidate.coordinates, "distance_km": candidate.distance_km, "duration_minutes": candidate.duration_minutes, "road_segments": candidate.road_segments, "aqi": {"average": metrics["aqi_average"], "maximum": metrics["aqi_maximum"], "category": aqi_category(metrics["aqi_average"])}, "traffic": {"score": metrics["traffic_score"], "level": metrics["traffic_level"], "delay_minutes": metrics["traffic_delay_minutes"]}, "weather": {"temperature_c": metrics["temperature_c"], "humidity_percent": metrics["humidity_percent"], "wind_speed_kph": metrics["wind_speed_kph"], "rain_probability": metrics["rain_probability"], "description": metrics["weather_description"], "impact_score": metrics["weather_impact_score"]}, "noise": {"decibels": noise.decibels, "model_version": noise.model_version, "contributors": noise.contributors, "explanation": noise.summary}, "risk": asdict(risk), "recommendations": item["recommendations"]})
    return serialized
