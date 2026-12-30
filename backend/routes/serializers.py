from rest_framework import serializers
from .preferences import CRITERIA


class RouteRequestSerializer(serializers.Serializer):
    preferences = serializers.ListField(
        child=serializers.ChoiceField(choices=CRITERIA), allow_empty=False,
        max_length=3, default=lambda: list(CRITERIA),
    )

    def validate_preferences(self, values):
        if len(set(values)) != len(values):
            raise serializers.ValidationError("Select each preference only once.")
        return values

    source = serializers.CharField(max_length=255, trim_whitespace=True)
    destination = serializers.CharField(max_length=255, trim_whitespace=True)

    def validate(self, attrs):
        if attrs["source"].casefold() == attrs["destination"].casefold():
            raise serializers.ValidationError("Source and destination must be different.")
        return attrs


class NoiseRequestSerializer(serializers.Serializer):
    traffic_score = serializers.IntegerField(min_value=0, max_value=100)
    motorcycle_share = serializers.IntegerField(min_value=0, max_value=100)
    bus_share = serializers.IntegerField(min_value=0, max_value=100)
    speed_kph = serializers.IntegerField(min_value=0, max_value=180)
    rain_probability = serializers.IntegerField(min_value=0, max_value=100)


class RiskRequestSerializer(serializers.Serializer):
    aqi = serializers.FloatField(min_value=0)
    noise_db = serializers.FloatField(min_value=0)
    traffic = serializers.FloatField(min_value=0, max_value=100)
    weather = serializers.FloatField(min_value=0, max_value=100)
