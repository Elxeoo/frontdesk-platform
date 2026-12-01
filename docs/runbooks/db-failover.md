# Database failover and restore runbook

What to do when the PostgreSQL primary is lost, and how to get data back from a backup. The steps and
numbers come from the [failover game day of 1 December 2026](../postmortems/2026-12-01-db-failover-game-day.md)
on the local k3d cluster (lab, synthetic traffic).

## How the database is set up

- CloudNativePG Cluster `frontdesk-db` in the `frontdesk` namespace: one primary and one replica with
  streaming replication, spread over nodes by CloudNativePG's default pod anti-affinity.
- The api connects through the `frontdesk-db-rw` Service, which always points at the current primary.
- `smartShutdownTimeout: 15`: a primary that is being stopped waits at most 15 s for clients before
  it shuts down; the replica is promoted only after that.
- Backups: none on a schedule. A backup is a `pg_dump` taken by hand and stored outside the cluster
  (see [Restore from a backup](#restore-from-a-backup)).

**Two copies are not a backup.** The replica receives every change from the primary within a second,
including a `DROP TABLE` or a `DELETE` without `WHERE`. It protects against losing a pod or a node, not
against losing data.

## Primary lost

### What happens without anyone acting

1. CloudNativePG sees that the primary is unhealthy (within 1 to 2 seconds when the pod is gone) and
   marks it `unhealthy`; the Cluster phase becomes `Failing over`.
2. It promotes the replica and moves `frontdesk-db-rw` to it.
3. The api's readiness check fails while it cannot reach the database, so Traefik stops sending it
   requests and answers `503`; requests already waiting on a connection time out.
4. When the new primary accepts connections, the api becomes ready again. The old instance comes back as
   a replica of the new primary.

Measured (lab): a crashed primary was replaced in about 20 s, with 18 s of failed requests at the
reception screen; a deleted primary in 19 s, with 8 s of failed requests.

### Check

```sh
kubectl get cluster frontdesk-db -n frontdesk \
  -o jsonpath='{.status.phase} primary={.status.currentPrimary} ready={.status.readyInstances}{"\n"}'
kubectl get pods -n frontdesk -l cnpg.io/cluster=frontdesk-db -L cnpg.io/instanceRole
kubectl get events -n frontdesk --field-selector involvedObject.name=frontdesk-db
```

`kubectl cnpg status` cannot show the instances here: it reads them through the API server's pod proxy
on port 8000, which the default-deny NetworkPolicy does not open to the API server.

### If it does not recover

- **Phase stays `Failing over` with the old primary still listed.** The old pod is still shutting
  down; it waits up to `smartShutdownTimeout` (15 s). Longer than that: check the pod's events and
  `kubectl logs <pod> -n frontdesk -c postgres`.
- **No replica is ready.** There is nothing to promote. Check the replica pod and its PVC; the
  database is down until an instance is ready again.
- **The new primary is up but the api stays not ready.** Check the api logs for connection errors and
  the NetworkPolicies `allow-app-to-db` and `allow-db-from-app`.
- **Instances cannot reach the API server** (`wait-for-get-cluster ... Will wait and retry` in the
  instance log): on k3d, check that `allow-db-to-apiserver` covers the server node's address
  (`kubectl get endpointslice -n default -l kubernetes.io/service-name=kubernetes`).

### Planned maintenance

To move the primary on purpose (before draining its node), promote the replica first instead of
deleting the primary pod:

```sh
kubectl cnpg promote frontdesk-db <replica-pod> -n frontdesk
```

## Restore from a backup

Use this when data is lost or damaged, not when a pod is lost: the replica already has the same damage.

### Take a backup

```sh
P=$(kubectl get cluster frontdesk-db -n frontdesk -o jsonpath='{.status.currentPrimary}')
kubectl exec -n frontdesk "$P" -c postgres -- pg_dump -U postgres -Fc frontdesk > frontdesk-$(date -u +%Y%m%dT%H%M%SZ).dump
```

Store the file outside the cluster: a backup inside the cluster is lost with it. Check that it is
readable:

```sh
kubectl exec -i -n frontdesk "$P" -c postgres -- pg_restore --list < frontdesk-<time>.dump | grep 'TABLE DATA'
```

### Restore into a new Cluster

Never restore over the live database: restore next to it, check the data, then copy back only what was
lost.

1. Create an empty Cluster in its own namespace, with the same image:

   ```yaml
   apiVersion: postgresql.cnpg.io/v1
   kind: Cluster
   metadata:
     name: frontdesk-restore
     namespace: restore-drill
   spec:
     instances: 1
     imageName: ghcr.io/cloudnative-pg/postgresql:18.6-system-trixie
     bootstrap:
       initdb:
         database: frontdesk
         owner: frontdesk
     storage:
       size: 1Gi
   ```

   ```sh
   kubectl create namespace restore-drill
   kubectl apply -f restore-cluster.yaml
   kubectl wait cluster/frontdesk-restore -n restore-drill --for=condition=Ready --timeout=300s
   ```

2. Load the backup and check it:

   ```sh
   kubectl exec -i -n restore-drill frontdesk-restore-1 -c postgres -- \
     pg_restore -U postgres -d frontdesk --exit-on-error < frontdesk-<time>.dump
   kubectl exec -n restore-drill frontdesk-restore-1 -c postgres -- \
     psql -U postgres -d frontdesk -c 'select count(*) from <table>'
   ```

3. Copy the lost table back into the live database (for a dropped table; for lost rows, copy them with
   `\copy` and a `WHERE` instead):

   ```sh
   kubectl exec -n restore-drill frontdesk-restore-1 -c postgres -- \
     pg_dump -U postgres -d frontdesk -t <table> > table.sql
   kubectl exec -i -n frontdesk "$P" -c postgres -- psql -U postgres -d frontdesk -v ON_ERROR_STOP=1 < table.sql
   ```

4. Delete the namespace: `kubectl delete namespace restore-drill`.

### RTO and RPO

| | Value | Measured how |
| --- | --- | --- |
| **RTO** (time to get the data back) | 27 s from the `DROP TABLE` to the table back in the live database: 22 s for the new Cluster, 3 s for `pg_restore`, 1 s to copy the table back. Detection is not included; in the drill it was immediate | Game day, 10.6 MB dump |
| **RPO** (data that can be lost) | Everything written after the last `pg_dump`. Backups are taken by hand, so nothing bounds it | By design |

With scheduled backups and continuous WAL archiving to Blob Storage (CloudNativePG's Barman Cloud plugin),
the RPO would drop to minutes; that is the next step listed in the README's known limitations.
