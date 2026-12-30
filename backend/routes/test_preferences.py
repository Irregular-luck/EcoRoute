from itertools import combinations
from unittest.mock import patch

from django.contrib.auth.models import User
from django.test import override_settings
from rest_framework.test import APITestCase

from .preferences import CRITERIA, rank
from .noise import NoiseResult
from .services import Candidate


@override_settings(OPENWEATHER_API_KEY="", WAQI_TOKEN="", TRAFFIC_API_KEY="")
class PreferenceTests(APITestCase):
    def setUp(self):
        self.client.force_authenticate(User.objects.create_user("tester"))
        self.trip = {"source": "Bengaluru", "destination": "Indiranagar"}

    @patch("routes.services.generate_routes")
    def test_seven_queries(self, generate):
        generate.return_value = [
            Candidate("A", [[77.59, 12.97], [77.64, 12.98]], 6, 20, []),
            Candidate("B", [[77.59, 12.97], [77.64, 12.99]], 7, 25, []),
        ]
        for size in range(1, 4):
            for keys in combinations(CRITERIA, size):
                response = self.client.post("/api/routes", dict(self.trip, preferences=keys), format="json")
                self.assertEqual(response.status_code, 200)
                routes = response.data["routes"]
                self.assertLessEqual(routes[0]["comparison"]["cost"], routes[1]["comparison"]["cost"])
                for route in routes:
                    terms = route["comparison"]["contributions"]
                    self.assertEqual(set(keys), set(terms))
                    self.assertAlmostEqual(sum(terms.values()), route["comparison"]["cost"])

    @patch("routes.services.generate_routes")
    @patch("routes.services.regional_noise")
    def test_station_forecast_and_demo_fallback(self, forecast, generate):
        generate.return_value = [
            Candidate("A", [[77.59, 12.97], [77.64, 12.98]], 6, 20, []),
            Candidate("B", [[77.59, 12.97], [77.64, 12.99]], 7, 20, []),
        ]
        forecast.side_effect = [NoiseResult(40, "blr-ridge-test", [], "Forecast", {"month": "2026-12"}), None]
        response = self.client.post("/api/routes", dict(self.trip, preferences=["noise"]), format="json")
        first, second = response.data["routes"]
        self.assertEqual(first["noise"]["model_version"], "blr-ridge-test")
        self.assertNotIn("noise", first["comparison"]["estimates"])
        self.assertIn("noise", second["comparison"]["estimates"])
        self.assertIn("Best match", first["recommendations"])
        self.assertNotIn("Lowest noise exposure", first["recommendations"])

    def test_invalid(self):
        for keys in [[], ["weather"], ["noise", "noise"]]:
            response = self.client.post("/api/routes", dict(self.trip, preferences=keys), format="json")
            self.assertEqual(response.status_code, 400)

    def test_zero_delay_and_ignored_metrics(self):
        rows = [dict(raw=dict(aqi=a, noise=n, traffic=t, time=5), estimates=[])
                for a, n, t in [(20, 200, 0), (10, 300, 0), (30, 1, 2)]]
        rank(rows, ["aqi", "traffic"])
        self.assertEqual([r["comparison"]["cost"] for r in rows], [.25, .5, 1.25])
        rank(rows, ["noise"])
        self.assertEqual(rows[0]["raw"]["noise"], 1)
