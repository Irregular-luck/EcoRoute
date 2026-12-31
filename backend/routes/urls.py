from . import account
from django.urls import path
from .views import AnalyticsView, LatestEnvironmentalView, NoisePredictionView, RiskCalculationView, RouteRecommendationView

urlpatterns = [
    path("me", account.Account.as_view()),
    path("me/places", account.Places.as_view()),
    path("me/places/<int:pk>", account.Place.as_view()),
    path("me/history", account.History.as_view()),
    path("me/history/<uuid:pk>", account.History.as_view()),
    path("me/favourites", account.Favourites.as_view()),
    path("me/favourites/<uuid:pk>", account.Favourite.as_view()),
    path("routes", RouteRecommendationView.as_view(), name="routes"),
    path("predict-noise", NoisePredictionView.as_view(), name="predict-noise"),
    path("calculate-risk", RiskCalculationView.as_view(), name="calculate-risk"),
    path("aqi", LatestEnvironmentalView.as_view(), name="aqi"),
    path("traffic", LatestEnvironmentalView.as_view(), name="traffic"),
    path("weather", LatestEnvironmentalView.as_view(), name="weather"),
    path("recommendation", LatestEnvironmentalView.as_view(), name="recommendation"),
    path("analytics", AnalyticsView.as_view(), name="analytics"),
]
