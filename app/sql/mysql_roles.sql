-- Least-privilege users for MySQL 8.4 -- variant ci-zangar-boranbai-2356.
-- Applied once on the PRIMARY by infra/modules/database/mysql.sh.tftpl; the
-- statements replicate to the replica. The __PLACEHOLDERS__ are replaced at boot
-- with passwords fetched from AWS Secrets Manager. Never commit real passwords.
--
-- The password policy (validate_password component, variant: length 12, symbol
-- NOT required -> special_char_count = 0) is installed by the boot script before
-- this file runs, so every password below is checked against it.

CREATE DATABASE IF NOT EXISTS tournaments CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

-- Schema: created here, by the boot script, so the application needs no DDL rights.
-- Must match the model in app/db.py (tests/test_policy.py checks the column list).
CREATE TABLE IF NOT EXISTS tournaments.items (
  id INTEGER NOT NULL AUTO_INCREMENT,
  title VARCHAR(200) NOT NULL,
  description TEXT NOT NULL,
  created_at DATETIME NOT NULL,
  attachment_key VARCHAR(300),
  attachment_name VARCHAR(200),
  attachment_type VARCHAR(100),
  PRIMARY KEY (id)
);

-- admin: schema owner, used by humans on the DB host via SSM, never by the app.
CREATE USER IF NOT EXISTS 'admin'@'localhost' IDENTIFIED BY '__ADMIN_PASSWORD__';
-- app_rw: the app. k3s nodes live in the app subnets 10.18.10.0/24 + 10.18.11.0/24
-- (= 10.18.10.0/23); pod traffic is SNATed to the node IP. CIDR hosts need MySQL >= 8.0.23.
CREATE USER IF NOT EXISTS 'app_rw'@'10.18.10.0/23' IDENTIFIED BY '__APP_RW_PASSWORD__' WITH MAX_USER_CONNECTIONS 50;
-- app_ro: reports / reads against the replica.
CREATE USER IF NOT EXISTS 'app_ro'@'10.18.10.0/23' IDENTIFIED BY '__APP_RO_PASSWORD__' WITH MAX_USER_CONNECTIONS 10;
-- repl: binlog replication from the replica in the other zone (db subnets 10.18.20.0/23 only).
CREATE USER IF NOT EXISTS 'repl'@'10.18.20.0/23' IDENTIFIED BY '__REPL_PASSWORD__' REQUIRE SSL;
-- backup: mysqldump for the hourly logical backup (runs on the replica).
CREATE USER IF NOT EXISTS 'backup'@'localhost' IDENTIFIED BY '__BACKUP_PASSWORD__';

GRANT ALL PRIVILEGES ON tournaments.* TO 'admin'@'localhost' WITH GRANT OPTION;
-- DML only. The app's create_all() at startup finds the table above and creates nothing.
GRANT SELECT, INSERT, UPDATE, DELETE ON tournaments.* TO 'app_rw'@'10.18.10.0/23';
GRANT SELECT ON tournaments.* TO 'app_ro'@'10.18.10.0/23';
GRANT REPLICATION SLAVE ON *.* TO 'repl'@'10.18.20.0/23';
GRANT SELECT, SHOW VIEW, TRIGGER, LOCK TABLES, EVENT, RELOAD, PROCESS, REPLICATION CLIENT ON *.* TO 'backup'@'localhost';

-- Evidence for the report (expected to FAIL):
--   as app_ro:  INSERT INTO tournaments.items(title) VALUES ('x');   -> ERROR 1142 INSERT command denied
--   as app_rw:  DROP TABLE tournaments.items;                        -> ERROR 1142 DROP command denied
--   as app_rw:  CREATE TABLE tournaments.t (id INT);                 -> ERROR 1142 CREATE command denied
--   as admin:   CREATE USER 'weak'@'localhost' IDENTIFIED BY 'Short1a';  -> ERROR 1819 does not satisfy policy
