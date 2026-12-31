from django.contrib.auth.models import User
from rest_framework.test import APITestCase


class AccountTests(APITestCase):
    def test_registration_requires_separate_login(self):
        data = {"username": "TripUser", "confirm_password": "Cloud9!River82", "email": "Trip@example.com", "password": "Cloud9!River82"}
        register = "/api/auth/register"
        response = self.client.post(register, data)
        self.assertEqual(response.status_code, 201)
        self.assertNotIn("access", response.data)
        self.assertTrue(User.objects.get().check_password(data["password"]))
        self.assertEqual(self.client.get("/api/analytics").status_code, 401)
        self.assertEqual(self.client.post("/api/routes", {}).status_code, 401)
        email = data["email"].lower()
        self.assertEqual(self.client.post(register, dict(data, email=email)).status_code, 400)
        login = "/api/auth/token"
        creds = {"username": email, "password": data["password"]}
        self.assertEqual(self.client.post(login, dict(creds, password="wrong")).status_code, 401)
        tokens = self.client.post(login, creds).data
        refreshed = self.client.post("/api/auth/token/refresh", {"refresh": tokens["refresh"]})
        self.client.credentials(HTTP_AUTHORIZATION="Bearer " + refreshed.data["access"])
        self.assertEqual(self.client.get("/api/analytics").status_code, 200)

    def test_invalid_registration(self):
        for email, password in [("bad", "Cloud9!River82"), ("user@example.com", "123")]:
            response = self.client.post("/api/auth/register", {"username":"tester", "confirm_password":password, "email": email, "password": password})
            self.assertEqual(response.status_code, 400)
        self.assertFalse(User.objects.exists())

    def test_private_data(self):
        from unittest.mock import patch
        from .services import Candidate
        from .models import RouteSearch
        owner = User.objects.create_user("old@example.com", email="old@example.com")
        other = User.objects.create_user("other@example.com")
        self.client.force_authenticate(owner)
        self.assertEqual(self.client.get("/api/me").data["username"], "")
        self.client.patch("/api/me", {"username":"Example","preferences":["traffic"]}, format="json")
        self.assertEqual(self.client.get("/api/me").data["preferences"], ["traffic"])
        place = self.client.post("/api/me/places", {"label":"Home","address":"Delhi"}).data["id"]
        with self.settings(OPENWEATHER_API_KEY="", TRAFFIC_API_KEY="", WAQI_TOKEN=""), patch(
            "routes.services.generate_routes", return_value=[Candidate("A", [[77,12],[78,13]], 5, 10, [])]):
            route = self.client.post("/api/routes", {"source":"Delhi","destination":"Mumbai"}).data["routes"][0]
        fav = "/api/me/favourites/" + route["id"]
        self.assertEqual(self.client.put(fav, {"nickname":"Daily"}).status_code, 200)
        self.assertEqual(self.client.get(fav).data["coordinates"][0], (77,12))
        self.client.force_authenticate(other)
        self.assertEqual(self.client.patch("/api/me", {"username":"example"}).status_code, 400)
        self.assertEqual(self.client.get("/api/me").data["locations"], [])
        self.assertEqual(self.client.delete(f"/api/me/places/{place}").status_code, 404)
        self.assertEqual(self.client.get("/api/me/history").data, [])
        self.assertEqual(self.client.get("/api/me/favourites").data, [])
        self.assertEqual(self.client.get("/api/analytics").data["analysed_routes"], 0)
        for method in (self.client.put,self.client.get,self.client.delete):
            self.assertEqual(method(fav).status_code, 404)
        self.client.force_authenticate(owner)
        self.assertEqual(len(self.client.get("/api/me/history").data), 1)
        self.client.delete("/api/me/history")
        self.assertEqual(self.client.get("/api/me/history").data, [])
        self.assertEqual(self.client.get(fav).status_code, 200)
        self.client.delete(fav)
        self.assertFalse(RouteSearch.objects.exists())
