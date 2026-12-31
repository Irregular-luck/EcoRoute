from django.contrib.auth.models import User
from django.contrib.auth.password_validation import validate_password
from django.db import IntegrityError, transaction
from rest_framework import serializers
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView


from .models import Profile


class UsernameForm(serializers.Serializer):
    username = serializers.RegexField(r"^[a-zA-Z0-9_]{3,30}$", max_length=30,
        error_messages={"invalid": "Use 3–30 letters, numbers or underscores."})

    def validate_username(self, value):
        others = Profile.objects.filter(username__iexact=value)
        if self.instance:
            others = others.exclude(pk=self.instance.pk)
        if others.exists():
            raise serializers.ValidationError("Username already taken.")
        return value


class Registration(UsernameForm):
    confirm_password = serializers.CharField(trim_whitespace=False, write_only=True)
    email = serializers.EmailField(max_length=150)
    password = serializers.CharField(trim_whitespace=False, write_only=True)

    def validate(self, attrs):
        if attrs.pop("confirm_password") != attrs["password"]:
            raise serializers.ValidationError({"confirm_password": "Passwords do not match."})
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
                user = User.objects.create_user(username=email, email=email, password=form.validated_data["password"])
                Profile.objects.create(user=user, username=form.validated_data["username"])
        except IntegrityError:
            if User.objects.filter(username=email).exists():
                return Response(duplicate, status=400)
            return Response({"username": ["Username already taken."]}, status=400)
        return Response({"detail": "Registration successful."}, status=201)
