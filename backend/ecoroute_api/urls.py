from django.contrib import admin
from routes.registration import RegisterView
from django.urls import include, path
from rest_framework_simplejwt.views import TokenObtainPairView, TokenRefreshView

urlpatterns = [
    path("api/auth/register", RegisterView.as_view()),
    path("admin/", admin.site.urls),
    path("api/", include("routes.urls")),
    path("api/auth/token", TokenObtainPairView.as_view(), name="token_obtain_pair"),
    path("api/auth/token/refresh", TokenRefreshView.as_view(), name="token_refresh"),
]
