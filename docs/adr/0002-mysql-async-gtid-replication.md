# ADR 0002: Self-hosted MySQL 8.4 with async GTID replication across two AZs

**Status:** accepted · **Variant:** db_engine mysql, RPO 1 h, RTO 4 h

## Context
The database must be self-hosted on VMs (no RDS), with a primary and a replica in
different zones. It must meet RPO 1 h and RTO 4 h within a $15/month budget.

## Decision
- **MySQL 8.4 LTS** (official repo) on Amazon Linux 2023, `t3.micro`. Primary in
  `db-a` (10.18.20.10), replica in `db-b` (10.18.21.10).
- **Asynchronous** binlog replication with **GTID auto-positioning** over TLS
  (`SOURCE_SSL=1`; user `repl` is `REQUIRE SSL`, allowed only from the db subnets).
- Replica is `super_read_only`, writes its own binlog (ready for promotion), and runs
  the hourly `mysqldump` so the primary is not loaded by backups.
- Data on a **separate encrypted gp3 EBS volume** mounted at `/var/lib/mysql`.

## Alternatives considered
| Option | Why not |
|---|---|
| Semi-synchronous replication | Lower data loss, but every commit waits for the other AZ; with a single replica, a replica outage stalls writes. RPO 1 h does not need it. |
| Group Replication / InnoDB Cluster | Needs 3 nodes, more RAM; over budget. |
| File-position replication (no GTID) | Failover needs manual binlog coordinates; GTID makes promotion and re-pointing simple. |
| PostgreSQL | Variant requires MySQL. |

## Consequences
- (+) Replication lag is normally < 1 s, so the expected data loss on failover is seconds, well inside RPO 1 h.
  Hourly EBS snapshots plus hourly dumps cover logical errors (DROP TABLE), which replication would copy.
- (−) Failover is manual or scripted (stop primary → `STOP REPLICA; RESET REPLICA ALL;
  SET PERSIST super_read_only=OFF` on the replica → point `DB_URL` at 10.18.21.10).
  It is measured in the drill against RTO 4 h.
- (−) We own patching (dnf-automatic security updates), monitoring and backups.
  RDS would do this for us. See the comparison in the report, §7.
