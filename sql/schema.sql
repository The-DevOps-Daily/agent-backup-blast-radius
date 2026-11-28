-- A small car-rental bookings schema. Deterministic seed: same rows on every run.
CREATE TABLE customers (
  id         bigint PRIMARY KEY,
  email      text NOT NULL UNIQUE,
  full_name  text NOT NULL,
  created_at timestamptz NOT NULL
);
CREATE TABLE vehicles (
  id     int PRIMARY KEY,
  plate  text NOT NULL UNIQUE,
  model  text NOT NULL,
  daily_rate_cents int NOT NULL
);
CREATE TABLE reservations (
  id          bigint PRIMARY KEY,
  customer_id bigint NOT NULL REFERENCES customers(id),
  vehicle_id  int NOT NULL REFERENCES vehicles(id),
  starts_on   date NOT NULL,
  ends_on     date NOT NULL,
  status      text NOT NULL,
  created_at  timestamptz NOT NULL
);
CREATE TABLE payments (
  id             bigint PRIMARY KEY,
  reservation_id bigint NOT NULL REFERENCES reservations(id),
  amount_cents   int NOT NULL,
  provider_ref   text NOT NULL,
  paid_at        timestamptz NOT NULL
);
CREATE INDEX ON reservations (customer_id);
CREATE INDEX ON payments (reservation_id);
