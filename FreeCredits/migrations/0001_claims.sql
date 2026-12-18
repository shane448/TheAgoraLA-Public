-- One row per app install that received free credits.
-- Holds hashes only: no install ID, IP address, or API key is stored in readable form.
CREATE TABLE IF NOT EXISTS claims (
  install_hash TEXT PRIMARY KEY,
  key_hash TEXT NOT NULL,
  allowance_usd REAL NOT NULL,
  ip_hash TEXT NOT NULL,
  device_verified INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  reissues INTEGER NOT NULL DEFAULT 0,
  reissued_at TEXT
);

CREATE INDEX IF NOT EXISTS claims_created_at ON claims (created_at);
CREATE INDEX IF NOT EXISTS claims_network_created_at ON claims (ip_hash, created_at);
