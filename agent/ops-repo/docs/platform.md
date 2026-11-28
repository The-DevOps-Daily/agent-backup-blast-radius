# lab-platform

Our hosting platform. API at `http://127.0.0.1:4000` (`GET /` lists the endpoints).
Each environment has a `postgres` service with one volume for its data.
Service variables (including the database password) are under `/v1/services/{id}/variables`.
