-- Push notifications: devices that asked for them (no account needed – nothing about the person,
-- only the device's push address and the chosen topics) and what the server last announced.

CREATE TABLE devices (
  token              TEXT PRIMARY KEY,     -- APNs device token (hex)
  platform           TEXT NOT NULL,        -- 'ios' (later 'android')
  environment        TEXT NOT NULL,        -- 'sandbox' (development build) | 'production'
  lang               TEXT NOT NULL,        -- cs | sk | pl – the language of the messages
  avalanche_level    INTEGER NOT NULL DEFAULT 0,  -- the avalanche danger level changed
  avalanche_bulletin INTEGER NOT NULL DEFAULT 0,  -- a new avalanche bulletin was published
  closures           INTEGER NOT NULL DEFAULT 0,  -- seasonal trail closures start / end
  created_at         INTEGER NOT NULL,
  updated_at         INTEGER NOT NULL
);

-- what was last seen / announced (avalanche levels, newest bulletin, closures already announced)
CREATE TABLE notify_state (
  key        TEXT PRIMARY KEY,
  value      TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
