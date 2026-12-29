from unittest.mock import patch

import requests
from django.test import SimpleTestCase, override_settings

from .services import RoutingUnavailable, build_recommendations, generate_routes


def road(offset=0, distance=10000):
    return {"geometry": {"coordinates": [[0, 0], [.05, offset], [.1, 0]]},
            "distance": distance, "duration": 600}


@override_settings(TRAFFIC_API_KEY="")
@patch("routes.services.sleep", return_value=None)
@patch("routes.services._request_routes")
class AlternativeTests(SimpleTestCase):
    def test_both_sides(self, fetch, _):
        fetch.side_effect = [[road()], [road(.01)], [road(-.01)]]
        routes = generate_routes((0, 0), (.1, 0))
        self.assertEqual([r.name for r in routes], ["Route A", "Route B", "Route C"])
        self.assertGreater(fetch.call_args_list[1].args[0][1][1], 0)
        self.assertLess(fetch.call_args_list[2].args[0][1][1], 0)

    def test_filter_and_stop(self, fetch, _):
        fetch.return_value = [road(), road(), road(.03, 17000), road(.01), road(-.01)]
        self.assertEqual(len(generate_routes((0, 0), (.1, 0))), 3)
        fetch.assert_called_once()

    def test_single_result(self, fetch, _):
        fetch.side_effect = [[road()], [road()], requests.Timeout()]
        with self.settings(OPENWEATHER_API_KEY="", WAQI_TOKEN="", TRAFFIC_API_KEY=""):
            result = build_recommendations("Bengaluru", "Indiranagar")
        self.assertEqual(len(result["routes"]), 1)
        self.assertEqual(result["routes"][0]["recommendations"], [])

    def test_no_fake_routes(self, fetch, _):
        fetch.return_value = []
        with self.assertRaises(RoutingUnavailable):
            generate_routes((0, 0), (.1, 0))

    def test_single_tomtom_route(self, fetch, _):
        endpoints = ((0, 0), (.1, 0))
        fetch.return_value = [road()]
        single = generate_routes(*endpoints)
        with patch("routes.services.generate_tomtom_routes", return_value=single):
            fetch.return_value = [road(), road(.01)]
            self.assertEqual(len(generate_routes(*endpoints)), 2)
            fetch.side_effect = requests.Timeout()
            self.assertEqual(generate_routes(*endpoints), single)
