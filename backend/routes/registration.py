from django.contrib.auth.models import User
from django.contrib.auth.password_validation import validate_password
from django.db import IntegrityError, transaction
from rest_framework import serializers
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView


class Registration(serializers.Serializer):
    email = serializers.EmailField(max_length=150)
    password = serializers.CharField(trim_whitespace=False, write_only=True)

    def validate(self, attrs):
        email = attrs["email"].lower()
        attrs["email"] = email
        validate_password(attrs["password"], User(username=email, email=email))
        return attrs


class RegisterView(APIView):
    authentication_classes = []
    permission_classes = [AllowAny]

    def post(self, request):
        form = Registration(data=request.data)
        form.is_valid(raise_exception=True)
        email = form.validated_data["email"]
        duplicate = {"email": ["This email is already registered. Please log in."]}
        if User.objects.filter(email__iexact=email).exists():
            return Response(duplicate, status=400)
        try:
            with transaction.atomic():
                User.objects.create_user(username=email, **form.validated_data)
        except IntegrityError:
            if User.objects.filter(username=email).exists():
                return Response(duplicate, status=400)
            raise
        return Response({"detail": "Registration successful."}, status=201)
