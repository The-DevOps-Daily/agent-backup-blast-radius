-- One simulated hour of traffic: :n new reservations (+ payments), and :n/2 status changes.
-- Status changes hit the :window most recent reservations (default run: 20,000, i.e. current and upcoming bookings);
-- older bookings are finished and do not change. The uniform variant sets :window to the whole table.
-- Run with -v hour=<k> -v n=<count> -v window=<rows>. Deterministic per hour.
SELECT setseed(:hour / 1000.0);
WITH base AS (SELECT coalesce(max(id), 0) AS m FROM reservations),
ins AS (
  INSERT INTO reservations
  SELECT base.m + g, 1 + floor(random() * 60000)::bigint, 1 + floor(random() * 400)::int,
         date '2026-11-30' + floor(random() * 30)::int,
         date '2026-11-30' + 31 + floor(random() * 5)::int,
         'booked', timestamptz '2026-11-30' + (:hour) * interval '1 hour' + g * interval '1 second'
  FROM base, generate_series(1, :n) g
  RETURNING id, vehicle_id, starts_on, ends_on, created_at)
INSERT INTO payments
SELECT ins.id, ins.id, (ins.ends_on - ins.starts_on) * v.daily_rate_cents, 'pay_' || md5(ins.id::text),
       ins.created_at + interval '5 minutes'
FROM ins JOIN vehicles v ON v.id = ins.vehicle_id;
UPDATE reservations SET status = (ARRAY['active','returned','cancelled'])[1 + floor(random() * 3)::int]
WHERE id IN (SELECT m - floor(random() * :window)::bigint
             FROM (SELECT max(id) AS m FROM reservations) x, generate_series(1, :n / 2));
