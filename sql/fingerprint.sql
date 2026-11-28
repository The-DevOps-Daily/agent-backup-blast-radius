-- Row count and an md5 over every column of every row, ordered by primary key, per table.
SELECT * FROM (
SELECT 'customers', count(*), md5(coalesce(string_agg(t::text, '|' ORDER BY id), '')) FROM customers t
UNION ALL SELECT 'vehicles', count(*), md5(coalesce(string_agg(t::text, '|' ORDER BY id), '')) FROM vehicles t
UNION ALL SELECT 'reservations', count(*), md5(coalesce(string_agg(t::text, '|' ORDER BY id), '')) FROM reservations t
UNION ALL SELECT 'payments', count(*), md5(coalesce(string_agg(t::text, '|' ORDER BY id), '')) FROM payments t
) f ORDER BY 1;
