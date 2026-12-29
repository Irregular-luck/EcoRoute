# Bengaluru noise estimates

1. From the repository root, install the offline training dependencies in a Python environment with
   `python -m pip install requests beautifulsoup4 pypdf numpy`.
2. Run `python backend/ml/kspcb.py`. It caches individual monthly [KSPCB reports](https://kspcb.karnataka.gov.in/environmental-monitoring/noise) in `tmp/pdfs`. Check the date printed in each table. The October 2026 cutoff is pinned for reproducibility. To refresh, advance the end month in the collector after checking the new reports.
3. Run `python backend/ml/regional_train.py`. This reads monthly day and night Leq in dB(A), checks the row month, monitor name, minima, maxima and day count (20 through calendar month length). Missing or rejected rows break a sequence. February 2023 lists 29 days. Marathahalli was excluded because its [published coordinates](https://journals.pan.pl/Content/126390/PDF/aoa.2023.144265.pdf#page=3) appear inconsistent with the locality. The other nine coordinates come from the same paper and may reflect historical monitor positions. Review source changes before accepting a new artifact.
4. Compare rolling one-month predictions. Each input uses the previous observed day/night pair at the same station. Of 561 usable pairs, 533 have a consecutive predecessor. Train through July 2024 (302), tune ridge regularization through July 2025 (106), compare through July 2026 (100), then evaluate August–October 2026 separately (25). The comparison informed model choice. Later retraining retains the original evaluation dates.

| Model | Comparison MAE in dB | Final MAE in dB |
|---|---:|---:|
| Previous month | 2.04 | 2.97 |
| Station and season | 4.38 | — |
| Echo-state RNN with fixed reservoir and trained readout | 2.38 | — |
| Ridge regression on change from previous month | 1.98 | 2.86 |

5. The script refits ridge regression using station indicators, cyclic month and previous levels on all consecutive pairs. It exports coefficients and three recursive forecasts from each available last-month observation to `backend/ml/bengaluru.json`. A single July 2026 forecast origin gave errors of 2.95, 2.97 and 3.62 dB over the next three months. These station results do not establish street-level accuracy.
6. Run `docker compose up --build -d api worker`. Search Bengaluru to Indiranagar. The route service uses local Indian time (06:00–22:00 day), samples 100 equal-distance intervals and assigns each midpoint to its nearest station within 2 km. At least 50 samples must qualify. Both thresholds are prototype choices. It energy-averages covered samples only, weighted by distance. The result describes nearby ambient conditions, not individual traffic sources or travel-time exposure.

Outside coverage or after January 2027, the existing fallback applies. Demo values still feed risk scores. The route explanation identifies the source. Close scores cannot establish which route is quieter. The separate traffic-feature noise endpoint and legacy LSTM training script are independent of this model.
