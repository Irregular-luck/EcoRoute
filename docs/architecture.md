# EcoRoute architecture

```mermaid
flowchart LR
  A[Flutter Android app] -->|POST /api/routes| B[Django REST API]
  B --> C[OSRM / OpenStreetMap]
  B --> D[AQI provider]
  B --> E[Traffic provider]
  B --> F[OpenWeatherMap]
  B --> G[Noise LSTM + SHAP]
  D --> H[Personalized ranking]
  E --> H
  F --> A
  G --> H
  H --> I[(PostgreSQL + PostGIS)]
  H --> B
  B --> A
  J[Celery + Redis] -->|refresh/cache tasks| B
```

The API owns provider-specific adaptation, validates route input, records the sampled inputs and outputs, and returns ranked routes in a mobile-friendly response. Provider calls must be cached by coordinate/time bucket in production to respect quotas.

## Personalized route cost

The app ranks up to three OSRM candidates. It samples the middle of each third of the projected road line. Each sample represents one third of total distance and one third of travel time. These are approximations. The raw criteria are:

- Air quality uses mean sampled AQI times route kilometres.
- Noise uses route minutes times the mean of `10^(predicted dB / 10)`. This is an uncalibrated energy proxy.
- Traffic uses route kilometres times mean estimated delay per kilometre. For valid speed readings this is `60 × max(0, 1/currentSpeed - 1/freeFlowSpeed)` in minutes per kilometre.

Divide each criterion by its median across the candidate routes. For a zero median use the maximum, or 1 if all candidates have zero cost. Average only the selected normalized values. Lower cost wins within that search. Equal costs keep their original order. No best-match label is assigned if all costs are equal.

This adapts [Funke and Storandt (2015), section 1](https://ad-publications.cs.uni-freiburg.de/GIS_personal_FS_2015.pdf) and [Salanova Grau et al. (2026), equations 2–3](https://doi.org/10.3390/smartcities9020024). The selected criteria, equal weights, candidate-level medians and sampling scheme are EcoRoute design choices. Scores are relative and cannot quantify health risk. Noise uses simulated inputs. Missing provider readings use demo estimates. See each route's `comparison.estimates`. The old risk fields and aggregate endpoint remain for compatibility and do not determine rankings.

## Data model

```mermaid
erDiagram
  ROUTE_SEARCH ||--o{ ROUTE : produces
  ROUTE ||--o{ ENVIRONMENTAL_READING : samples
  ROUTE ||--|| NOISE_PREDICTION : has
  NOISE_PREDICTION ||--|| SHAP_EXPLANATION : explains
  ROUTE ||--|| ROUTE_SCORE : receives
  USER ||--o{ SAVED_ROUTE : saves
  ROUTE ||--o{ SAVED_ROUTE : is_saved
  ROUTE_SEARCH {
    uuid id PK
    point source
    point destination
  }
  ROUTE {
    uuid id PK
    linestring geometry
    decimal distance_km
  }
  ENVIRONMENTAL_READING {
    int aqi_average
    int traffic_score
    int weather_impact_score
  }
  NOISE_PREDICTION {
    decimal predicted_db
    json input_features
  }
  ROUTE_SCORE {
    int environmental_risk_score
    string category
  }
```

## ML lifecycle

Use `backend/ml/train_noise.py` with timestamp-ordered, road-segment-labelled observations. It uses a sequence LSTM, saves a Keras artifact plus scaler, and exposes a SHAP GradientExplainer adapter. Register a model version, its evaluation metrics, and the data window before promoting it. The API deliberately serves a labelled deterministic baseline until a trained artifact is present; it does not claim demo estimates are LSTM inference.
