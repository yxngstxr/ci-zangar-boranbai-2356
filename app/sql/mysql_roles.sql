-- Least-privilege users for MySQL 8.4 -- variant ci-zangar-boranbai-2356.
-- Rendered at boot by infra/scripts/mysql-primary.sh: the __PLACEHOLDERS__ are
-- replaced with passwords fetched from AWS Secrets Manager. Never commit real ones.
--
-- Password policy (variant: min length 12, symbol NOT required) is also set
-- persistently in /etc/mysql/conf.d/policy.cnf so it survives restarts:
--   validate_password.length            = 12
--   validate_password.policy            = MEDIUM
--   validate_password.mixed_case_count  = 1
--   validate_password.number_count      = 1
--   validate_password.special_char_count = 0   <- no symbol required

INSTALL COMPONENT IF NOT EXISTS 'file://component_validate_password';
SET PERSIST validate_password.length = 12;
SET PERSIST validate_password.policy = 'MEDIUM';
SET PERSIST validate_password.mixed_case_count = 1;
SET PERSIST validate_password.number_count = 1;
SET PERSIST validate_password.special_char_count = 0;

CREATE DATABASE IF NOT EXISTS tournaments CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

-- admin: schema owner, used by humans on the DB host via SSM, never by the app.
CREATE USER IF NOT EXISTS 'admin'@'localhost'  IDENTIFIED BY '__ADMIN_PASSWORD__';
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
-- CREATE/ALTER/INDEX because the app creates its tables on startup (SQLAlchemy create_all).
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON tournaments.* TO 'app_rw'@'10.18.10.0/23';
GRANT SELECT ON tournaments.* TO 'app_ro'@'10.18.10.0/23';
GRANT REPLICATION SLAVE ON *.* TO 'repl'@'10.18.20.0/23';
GRANT SELECT, SHOW VIEW, TRIGGER, LOCK TABLES, EVENT, RELOAD, PROCESS, REPLICATION CLIENT ON *.* TO 'backup'@'localhost';

FLUSH PRIVILEGES;

-- Evidence for the report (expected to FAIL):
--   as app_ro:  INSERT INTO tournaments.items(title) VALUES ('x');   -> ERROR 1142 INSERT command denied
--   as app_rw:  DROP TABLE tournaments.items;                        -> ERROR 1142 DROP command denied
--   as admin:   CREATE USER 'weak'@'%' IDENTIFIED BY 'short1A';      -> ERROR 1819 does not satisfy policy
