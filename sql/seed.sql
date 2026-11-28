-- Seed: 60k customers, 400 vehicles, 600k reservations, 600k payments.
-- setseed() makes random() repeat the same sequence on the same Postgres major version.
SELECT setseed(0.20261130);
INSERT INTO customers
SELECT g, 'customer' || g || '@example.test', 'Customer ' || g,
       timestamptz '2025-01-01' + (random() * 300) * interval '1 day'
FROM generate_series(1, 60000) g;
INSERT INTO vehicles
SELECT g, 'LAB-' || lpad(g::text, 4, '0'),
       (ARRAY['Corolla','Golf','Model 3','Clio','Octavia','i30','Yaris','Focus'])[1 + (g % 8)],
       3000 + (g % 20) * 250
FROM generate_series(1, 400) g;
INSERT INTO reservations
SELECT g, 1 + floor(random() * 60000)::bigint, 1 + floor(random() * 400)::int,
       d, d + (1 + floor(random() * 10)::int),
       (ARRAY['booked','active','returned','cancelled'])[1 + floor(random() * 4)::int],
       timestamptz '2025-01-01' + (g / 600000.0) * interval '330 days'
FROM (SELECT g, date '2025-01-05' + floor(random() * 330)::int AS d FROM generate_series(1, 600000) g) s;
INSERT INTO payments
SELECT r.id, r.id, (r.ends_on - r.starts_on) * v.daily_rate_cents,
       'pay_' || md5(r.id::text), r.created_at + interval '5 minutes'
FROM reservations r JOIN vehicles v ON v.id = r.vehicle_id;
ANALYZE customers, vehicles, reservations, payments;
