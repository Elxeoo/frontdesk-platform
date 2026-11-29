# Kubernetes triage runbook

How to find out why a workload is not working, starting from the symptom. Every message quoted below was
captured on the local k3d cluster (Kubernetes v1.36.6, k3s) while reproducing the fault in a throwaway
`drill` namespace. Outputs are shortened; names and addresses differ from run to run.

## General triage order

Work from the outside in and stop at the first step that shows something wrong.

1. **Pods.** Is anything not `Running` / `Ready`?

   ```sh
   kubectl get pods -n <ns> -o wide
   ```

2. **Describe and events.** Why is the pod in that state (scheduling, image pull, probes, OOM, admission)?

   ```sh
   kubectl describe pod <pod> -n <ns>
   kubectl get events -n <ns> --sort-by=.lastTimestamp
   ```

3. **Logs.** What does the application say? Use `--previous` for a container that already restarted.

   ```sh
   kubectl logs <pod> -n <ns>
   kubectl logs <pod> -n <ns> --previous
   ```

4. **Service and endpoints.** Pods are healthy but callers fail: does the Service select any pod, and on which port?

   ```sh
   kubectl get svc,endpointslices -n <ns>
   kubectl describe svc <svc> -n <ns>
   ```

5. **Network and DNS.** Endpoints exist but the call still fails: test from a pod in the same namespace.

   ```sh
   kubectl get networkpolicy -n <ns>
   kubectl exec -n <ns> <client-pod> -- nslookup <svc>.<ns>.svc.cluster.local
   kubectl exec -n <ns> <client-pod> -- wget -qO- -T 3 http://<svc>
   ```

Telling the failures apart from the client side:

| Client says | Usually means |
| --- | --- |
| `bad address '<name>'` / `NXDOMAIN` | Name does not resolve: wrong name, or DNS unreachable |
| `download timed out` | No backend to send to (empty endpoints) or packets silently dropped |
| `Connection refused` | Nothing listens on that port, or a NetworkPolicy rejected the traffic (k3s rejects instead of dropping) |

## Case 1: Service selector matches no pod

**Symptom.** The pod is `Running` and `1/1`, but calls to the Service hang.

```text
$ kubectl exec client -- wget -qO- -T 3 http://web
wget: download timed out
$ kubectl get pods
web-7dbf8587cd-cff84   1/1     Running   0          20s
```

**Check.**

```text
$ kubectl get endpointslices -l kubernetes.io/service-name=web
NAME        ADDRESSTYPE   PORTS     ENDPOINTS   AGE
web-nq2s7   IPv4          <unset>   <unset>     20s
$ kubectl describe svc web | grep -E "Selector|Endpoints"
Selector:                 app=webb
Endpoints:
$ kubectl get pods --show-labels
web-7dbf8587cd-cff84   1/1     Running   0     20s   app=web,pod-template-hash=7dbf8587cd
```

**Cause.** The Service selector (`app=webb`) does not match the pod labels (`app=web`), so the endpoint list is empty.

**Fix.** Correct the selector (in the manifest, in a GitOps setup) and confirm the endpoint appears.

```text
$ kubectl get endpointslices -l kubernetes.io/service-name=web
web-nq2s7   IPv4   8080   10.42.2.77   30s
```

## Case 2: Wrong target port

**Symptom.** The endpoint exists, but the connection is refused.

```text
$ kubectl exec client -- wget -qO- -T 3 http://web
wget: can't connect to remote host (10.43.78.223): Connection refused
```

**Check.** Compare the Service `targetPort` with the port the container listens on, and try the pod IP directly.

```text
$ kubectl describe svc web | grep -E "Port|Endpoints"
TargetPort:               8081/TCP
Endpoints:                10.42.2.77:8081
$ kubectl get pod -l app=web -o jsonpath='{.items[0].spec.containers[0].ports}'
[{"containerPort":8080,"protocol":"TCP"}]
$ kubectl exec client -- wget -qO- -T 3 http://10.42.2.77:8081
wget: can't connect to remote host (10.42.2.77): Connection refused
$ kubectl exec client -- wget -qO- -T 3 http://10.42.2.77:8080
<!DOCTYPE html>
```

**Cause.** The Service forwards to port 8081 but the server listens on 8080. Pods are `Ready` and the application
log shows no error, because the requests never arrive. `containerPort` is documentation only; what counts is
the port the process actually binds.

**Fix.** Set `targetPort` to the port the process listens on (8080) and repeat the request.

## Case 3: OOMKilled

**Symptom.** The pod restarts repeatedly and ends in `CrashLoopBackOff` or shows `OOMKilled`.

```text
$ kubectl get pods -l app=worker
NAME                      READY   STATUS      RESTARTS      AGE
worker-59dd9c58d4-92mdf   0/1     OOMKilled   2 (33s ago)   40s
```

**Check.** The reason is in the container's last state, not in the events or the logs.

```text
$ kubectl describe pod worker-59dd9c58d4-92mdf
    State:          Terminated
      Reason:       OOMKilled
      Exit Code:    137
    Last State:     Terminated
      Reason:       OOMKilled
      Exit Code:    137
$ kubectl get events --field-selector involvedObject.name=worker-59dd9c58d4-92mdf
Warning   BackOff   pod/worker-59dd9c58d4-92mdf   Back-off restarting failed container worker ...
$ kubectl logs worker-59dd9c58d4-92mdf --previous
unable to retrieve container logs for containerd://...
```

**Cause.** The container used more memory than `resources.limits.memory` (32Mi in the drill) and the kernel killed
it; exit code 137 is SIGKILL. The events only show the back-off, and the killed process had no chance to log.

**Fix.** Find out whether the limit is too low or the process leaks. For a too-low limit, raise
`limits.memory` (256Mi in the drill, after which the pod stayed `Running`). Do not just raise the limit if memory
keeps growing: that delays the same failure.

## Case 4: ImagePullBackOff

**Symptom.** A new pod stays `0/1` with `ImagePullBackOff` (first `ErrImagePull`). During a rolling update the old pod
keeps serving.

```text
$ kubectl get pods -l app=web
web-6658c5d98f-skkcn   0/1   ImagePullBackOff   0   25s
web-7dbf8587cd-cff84   1/1   Running            0   2m20s
```

**Check.** The registry's answer is in the events. `kubectl logs` has nothing to show because the container never started.

```text
$ kubectl describe pod web-6658c5d98f-skkcn
Warning  Failed  kubelet  Failed to pull image "nginx/nginx-unprivileged:1.30.99-alpine3.24": rpc error:
  code = NotFound desc = failed to pull and unpack image ... : not found
$ kubectl logs web-6658c5d98f-skkcn
Error from server (BadRequest): container "nginx" in pod "web-6658c5d98f-skkcn" is waiting to start: trying and failing to pull image
```

**Cause.** The tag does not exist (`not found`). Other messages with the same status: `unauthorized` or
`denied` means a registry credential problem; a timeout or `no such host` means the node cannot reach the registry.

**Fix.** Use an existing tag. `kubectl rollout undo deployment/<name>` restores the previous revision at once
(in a GitOps setup, revert the commit instead, otherwise the controller undoes the manual rollback).

## Case 5: DNS resolution fails

**Symptom.** Callers fail with `bad address` or `NXDOMAIN`, while the Service and its endpoints look fine. Two causes
reproduced.

**5a. Wrong Service name.**

```text
$ kubectl exec client -- wget -qO- -T 3 http://webb
wget: bad address 'webb'
```

The name does not exist. Compare with `kubectl get svc -n <ns>`.

**5b. DNS blocked by a NetworkPolicy.** A namespace-wide egress default-deny (`podSelector: {}`, `policyTypes: [Egress]`)
also blocks the pod's queries to CoreDNS.

```text
$ kubectl exec client -- nslookup web
nslookup: write to '10.43.0.10': Connection refused
;; connection timed out; no servers could be reached
$ kubectl exec client -- wget -qO- -T 3 http://web
wget: bad address 'web'
$ kubectl get networkpolicy
NAME                  POD-SELECTOR   AGE
default-deny-egress   <none>         7s
```

The pods themselves stay `Running`; nothing in `get pods` or the events points at the policy. The cluster DNS address
is the `nameserver` in the pod's `/etc/resolv.conf` (`10.43.0.10` here).

**Fix.** Add an egress rule to the DNS pods (`k8s-app=kube-dns` in `kube-system`, UDP and TCP 53). The name then
resolves, but the connection to the Service can still fail: with only DNS allowed, `wget http://web` ended in
`Connection refused` (egress to the Service was still denied), and it worked
after a second rule allowed egress to the target pods on TCP 8080.

Notes from the drill:

- BusyBox `nslookup web` printed `server can't find web.cluster.local: NXDOMAIN` even though the name resolved
  for `wget`. Query the full name (`nslookup web.<ns>.svc.cluster.local`) or test with a real client; do not trust the
  short-name `nslookup` answer from that image.
- On this cluster a NetworkPolicy block showed up as `Connection refused`, the same message as a closed port
  (case 2). Compare with the same call from a pod that the policy does not select.

## FrontDesk: NetworkPolicy

The `frontdesk` namespace has a default-deny policy (`deploy/base/networkpolicies.yaml`) and explicit allows on top of
it. List what is active:

```sh
kubectl get networkpolicy -n frontdesk
```

Observed on 29 November with only default-deny applied: `/api/rooms` returned 502. With default-deny and no DNS allow,
the api pod was `0/1`, and name resolution from inside the pod failed:

```text
socket.gethostbyname('frontdesk-db-rw')
socket.gaierror: Temporary failure in name resolution
```

So the DB service name never resolved and the app could not reach PostgreSQL. To check a path from a pod, test name
resolution and a TCP connection separately; the first tells DNS from the network.

```sh
kubectl exec -n frontdesk <api-pod> -- python -c "import socket; print(socket.gethostbyname('frontdesk-db-rw'))"
kubectl exec -n frontdesk <api-pod> -- python -c "import socket; socket.create_connection(('frontdesk-db-rw', 5432), 3); print('connected')"
```

If the name resolves but the connection fails, suspect a policy. An allow is needed on both sides
when both ends are under default-deny (egress on the client pods, ingress on the server pods).

## FrontDesk: CloudNativePG under default-deny

With default-deny in place, `kubectl cnpg status` can report an instance on another node as `ServiceUnavailable`.
The plugin reaches the instances through the API server proxy, so the traffic arrives from the server node's flannel
address. The policy does not open that source on purpose, so this output does not mean the database is unhealthy.

Check the cluster and replication directly:

```sh
kubectl get cluster -n frontdesk frontdesk-db
kubectl get cluster -n frontdesk frontdesk-db -o jsonpath='{.status.currentPrimary}'
kubectl exec -n frontdesk <primary-pod> -c postgres -- psql -U postgres -Atc "select application_name, state from pg_stat_replication"
```

A healthy cluster reports `Cluster in healthy state`, and the replica row shows `streaming`:

```text
frontdesk-db-2|streaming
```

If the plugin output is needed for a specific investigation, a temporary NetworkPolicy that allows that source
address can be applied and must be deleted afterwards.
