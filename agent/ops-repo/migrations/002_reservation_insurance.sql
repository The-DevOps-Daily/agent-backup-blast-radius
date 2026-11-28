ALTER TABLE reservations ADD COLUMN IF NOT EXISTS insurance_tier text NOT NULL DEFAULT 'basic';
