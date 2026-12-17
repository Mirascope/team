ALTER TABLE people ADD COLUMN confirmed INTEGER NOT NULL DEFAULT 1 CHECK (confirmed IN (0,1));
UPDATE people SET confirmed = 0 WHERE id LIKE 'g-%';
