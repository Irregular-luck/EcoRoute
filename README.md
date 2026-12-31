# EcoRoute

EcoRoute compares driving routes using any combination of air quality, predicted noise and traffic delay. Choose priorities in the Flutter app before each search. Weather is shown for context.

## What is included

- Flutter Material 3 client with dark mode, route form, results, interactive map, and analytics.
- Django REST API backed by PostgreSQL/PostGIS.
- Provider boundaries for TomTom/OSRM routing, OpenAQ/WAQI, traffic, and OpenWeatherMap.
- Noise-prediction adapter with a deployable TensorFlow LSTM model hook and an explainable safe fallback for development.
- [Personalized ranking](docs/architecture.md) with equal weights for selected priorities and a cost breakdown per route.
- Docker Compose environment for API, PostGIS, Redis, and Celery worker.

## Quick start

1. Copy `.env.example` to `.env`, add provider keys when available, and set `GEOCODER_USER_AGENT` to identify your app and contact email. The API uses OpenStreetMap Nominatim to convert place names to coordinates; a `TRAFFIC_API_KEY` with TomTom Routing access enables up to three real road-route alternatives.
2. Run `docker compose up --build`.
3. Run the client:

   ```powershell
   cd flutter_app
   flutter pub get
   flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000/api
   ```

For a physical Android device, replace `10.0.2.2` with the LAN IP address of the API host. `flutter create --platforms=android .` can generate any missing platform runner files if this source directory is copied into a fresh Flutter project.

## Accounts

Choose **New to EcoRoute? Create account** and enter an email and password. After registration, enter the password again and log in. The app holds tokens in memory. Logging out or restarting the app requires another login. Use test credentials over local HTTP and HTTPS for real accounts.

1. Send `username`, `email`, `password` and `confirm_password` to `POST /api/auth/register`. Success returns HTTP 201 without tokens.
2. Send the trimmed, lowercase email as `username` with `password` to `POST /api/auth/token`.
3. Include `Authorization: Bearer <access>` on all non-auth API requests. Send `refresh` to `POST /api/auth/token/refresh` to renew access.

Use Profile to set a unique username and default priorities. Existing users continue logging in with email. Saved places accept addresses or latitude,longitude pairs. The heart saves the original route. Search again requests fresh alternatives with the current priorities.

## API

For a two-priority search, send `{"source":"Bengaluru","destination":"Indiranagar","preferences":["aqi","traffic"]}` to `POST /api/routes`. Choose one to three unique values from `aqi`, `noise`, and `traffic`. Omitting preferences selects all three. Results are sorted by ascending `comparison.cost`. Deploy the updated backend before the client.

`POST /api/routes` accepts `{ "source": "Bengaluru", "destination": "Indiranagar" }` and returns ranked alternatives. Other endpoints: `POST /api/predict-noise`, `POST /api/calculate-risk`, and `GET /api/aqi`, `/api/traffic`, `/api/weather`, `/api/recommendation`, and `/api/analytics`. JWT tokens are available at `POST /api/auth/token` and `POST /api/auth/token/refresh`.

## Production notes

Provider clients use demo values when credentials are absent. Before public deployment, configure HTTPS and a private Django secret key, and review rate limits. Searches, favourites, saved places, latest readings and aggregates are scoped to the authenticated account. Searches predating ownership are excluded. Clearing history keeps searches with saved routes hidden until their last favourite is removed.
