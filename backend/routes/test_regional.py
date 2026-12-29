from datetime import datetime, timezone
from unittest import TestCase

from .noise import regional_model, regional_noise


class RegionalTests(TestCase):
    def test_day_night_and_coordinate_order(self):
        station = regional_model()["stations"]["Domlur"]
        month = sorted(station["forecast"])[0]
        lon, lat = station["lat_lon"][::-1]
        path = [[lon, lat], [lon + .001, lat]]
        for hour, index in [("00:30", 0), ("16:30", 1)]:
            when = datetime.fromisoformat(f"{month}-01T{hour}+00:00")
            result = regional_noise(path, when)
            self.assertEqual(result.decibels, station["forecast"][month][index])
            self.assertEqual(result.inputs["station_samples"], {"Domlur": 100})

    def test_insufficient_coverage_and_expired_model(self):
        when = datetime(2026, 12, 1, tzinfo=timezone.utc)
        self.assertIsNone(regional_noise([[75.77, 11.24], [76.24, 9.96]], when))
        self.assertIsNone(regional_noise([[77.638, 12.96], [77.64, 12.0]], when))
        self.assertIsNone(regional_noise([[77.638, 12.96], [77.64, 12.96]], when.replace(year=2035)))
