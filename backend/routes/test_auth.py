from django.contrib.auth.models import User
from rest_framework.test import APITestCase


class AccountTests(APITestCase):
    def test_registration_requires_separate_login(self):
        data = {"email": "Trip@example.com", "password": "Cloud9!River82"}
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
            response = self.client.post("/api/auth/register", {"email": email, "password": password})
            self.assertEqual(response.status_code, 400)
        self.assertFalse(User.objects.exists())
