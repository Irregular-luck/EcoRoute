from django.db import IntegrityError, transaction
from django.shortcuts import get_object_or_404
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import Profile, Route, RouteSearch, SavedLocation, SavedRoute
from .preferences import CRITERIA
from .registration import UsernameForm


class ProfileForm(UsernameForm):
    preferences = serializers.ListField(child=serializers.ChoiceField(choices=CRITERIA),
                                       allow_empty=False, max_length=3)

    def validate_preferences(self, value):
        if len(set(value)) != len(value):
            raise serializers.ValidationError("Choose each priority once.")
        return value


class Account(APIView):
    def get(self, request):
        user = request.user
        profile, _ = Profile.objects.get_or_create(user=user)
        return Response(dict(username=profile.username or "", email=user.email,
            preferences=profile.preferences or list(CRITERIA),
            locations=list(SavedLocation.objects.filter(user=user).order_by("label").values("id","label","address")),
            favourites=[str(pk) for pk in SavedRoute.objects.filter(user=user).values_list("route_id", flat=True)]))

    def patch(self, request):
        profile, _ = Profile.objects.get_or_create(user=request.user)
        form = ProfileForm(profile, data=request.data, partial=True)
        form.is_valid(raise_exception=True)
        try:
            with transaction.atomic():
                Profile.objects.filter(pk=profile.pk).update(**form.validated_data)
        except IntegrityError:
            return Response({"detail":"Username already taken."}, status=400)
        return self.get(request)


class LocationForm(serializers.ModelSerializer):
    class Meta:
        model = SavedLocation
        fields = ["id", "label", "address"]


class Places(APIView):
    def post(self, request):
        form = LocationForm(data=request.data)
        form.is_valid(raise_exception=True)
        form.save(user=request.user)
        return Response(form.data, status=201)


class Place(APIView):
    def put(self, request, pk):
        place = get_object_or_404(SavedLocation, pk=pk, user=request.user)
        form = LocationForm(place, data=request.data)
        form.is_valid(raise_exception=True)
        form.save()
        return Response(form.data)

    def delete(self, request, pk):
        get_object_or_404(SavedLocation, pk=pk, user=request.user).delete()
        return Response(status=204)


class History(APIView):
    def get(self, request):
        searches = RouteSearch.objects.filter(user=request.user, hidden=False).order_by("-created_at")
        return Response(list(searches.values("id","source_label","destination_label","created_at","preferences")))

    @transaction.atomic
    def delete(self, request, pk=None):
        searches = RouteSearch.objects.filter(user=request.user, hidden=False)
        if pk:
            searches = searches.filter(pk=pk)
            if not searches.exists():
                return Response(status=404)
        # Keep the original geometry only for routes the user has bookmarked.
        searches.filter(routes__savedroute__user=request.user).update(hidden=True)
        searches.delete()
        return Response(status=204)


class Favourites(APIView):
    def get(self, request):
        saved = SavedRoute.objects.filter(user=request.user, route__search__user=request.user)
        return Response([dict(id=item.route_id, nickname=item.nickname, saved_at=item.saved_at,
                              source_label=item.route.search.source_label,
                              destination_label=item.route.search.destination_label,
                              distance=item.route.distance_km, minutes=item.route.duration_minutes)
                         for item in saved.select_related("route__search").order_by("-saved_at")])


class Favourite(APIView):
    def get(self, request, pk):
        item = get_object_or_404(SavedRoute, user=request.user, route_id=pk, route__search__user=request.user)
        return Response({"coordinates": item.route.geometry.coords})

    @transaction.atomic
    def put(self, request, pk):
        route = get_object_or_404(Route, pk=pk, search__user=request.user)
        item, _ = SavedRoute.objects.get_or_create(user=request.user, route=route)
        if "nickname" in request.data:
            item.nickname = serializers.CharField(max_length=64, allow_blank=True).run_validation(request.data["nickname"])
            item.save(update_fields=["nickname"])
        return Response({"nickname":item.nickname})

    @transaction.atomic
    def delete(self, request, pk):
        item = get_object_or_404(SavedRoute, user=request.user, route_id=pk, route__search__user=request.user)
        search = item.route.search
        item.delete()
        if search.hidden and not SavedRoute.objects.filter(route__search=search).exists():
            search.delete()
        return Response(status=204)
