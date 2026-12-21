-- Asia/Shanghai calendar days since 1970-01-01. Only pseudonyms and closed flags.
CREATE TABLE IF NOT EXISTS usage_days (
  installation TEXT NOT NULL CHECK(length(installation)=64),
  day INTEGER NOT NULL,
  first_day INTEGER NOT NULL CHECK(first_day<=day),
  build INTEGER NOT NULL CHECK(build>0),
  flags INTEGER NOT NULL CHECK(flags BETWEEN 0 AND 31),
  PRIMARY KEY(installation,day)
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS usage_by_day ON usage_days(day, installation);
CREATE TABLE IF NOT EXISTS usage_totals (
  singleton INTEGER PRIMARY KEY CHECK(singleton=1),
  activations INTEGER NOT NULL DEFAULT 0
);
INSERT OR IGNORE INTO usage_totals VALUES(1,0);
-- Count only a new installation's first received row, including delayed first uploads.
CREATE TRIGGER IF NOT EXISTS usage_first AFTER INSERT ON usage_days
WHEN NOT EXISTS (SELECT 1 FROM usage_days WHERE installation=NEW.installation AND day<>NEW.day)
 AND NEW.day-NEW.first_day<7
BEGIN
  UPDATE usage_totals SET activations=activations+1 WHERE singleton=1;
END;
