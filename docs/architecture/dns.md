# DNS

This page shows how a name resolves at each layer, and what to do when the DNS settings of a host change. For the networks, see [`private-network.md`](private-network.md). For the public path, see [`public-traffic.md`](public-traffic.md). For the clusters, see [`clusters.md`](clusters.md). The index is [`README.md`](README.md).

## Layers

Each layer copies its upstream list from the layer below it. A change at the host does not reach a layer that already holds a copy.

| Layer             | Resolver                             | Source of the upstream list                                       | When it picks up a change           |
| ----------------- | ------------------------------------ | ----------------------------------------------------------------- | ----------------------------------- |
| Vultr host        | `/etc/resolv.conf` (plain file)      | The Vultr resolvers in the file                                   | At once, on the next lookup         |
| DigitalOcean host | `systemd-resolved` stub `127.0.0.53` | The DigitalOcean resolvers of `systemd-resolved`                  | At once, on the next lookup         |
| Docker container  | Embedded DNS `127.0.0.11`            | `/etc/resolv.conf` of the host, when Docker creates the container | When the container is created again |
| k3s pod           | CoreDNS `10.43.0.10`                 | The resolver file of the node, copied when the CoreDNS pod starts | When the CoreDNS pod restarts       |
| Operator device   | MagicDNS `100.100.100.100`           | The Tailscale client                                              | At once                             |
| Public name       | Cloudflare (authoritative)           | The zone of Cloudflare                                            | After the TTL of the record         |

## Vultr Host

A Vultr host has a plain file `/etc/resolv.conf` with the Vultr resolvers. `systemd-resolved` does not manage the file. Tailscale DNS is off, so `tailscaled` does not change the file.

```mermaid
flowchart LR
  app["Process on the host"] --> file["/etc/resolv.conf<br/>(plain file)"]
  file --> vultr["Vultr resolvers"]
  vultr --> pub["Public name"]
```

## DigitalOcean Host

The nodes of `ops-backoffice-tools` run on DigitalOcean. Their `/etc/resolv.conf` links to the `systemd-resolved` stub. The kubelet and CoreDNS use `/run/systemd/resolve/resolv.conf`, which holds the DigitalOcean resolvers.

```mermaid
flowchart LR
  app["Process on the host"] --> stub["/etc/resolv.conf<br/>to stub 127.0.0.53"]
  stub --> sd["systemd-resolved"]
  sd --> do["DigitalOcean resolvers"]
  do --> pub["Public name"]
```

## Docker Container

A container on a Swarm node uses the embedded DNS of Docker. Docker sets the upstream servers when it creates the container. A name of another service resolves inside the overlay network.

```mermaid
flowchart LR
  c["Container"] --> emb["Embedded DNS<br/>127.0.0.11"]
  emb -->|"service names"| ov["Overlay network"]
  emb -->|"other names: upstreams fixed<br/>at container creation"| host["Resolvers of the host<br/>(/etc/resolv.conf at that time)"]
  host --> pub["Public name"]
```

## k3s Pod

A pod uses CoreDNS at `10.43.0.10` (the `kube-dns` Service). The Corefile of k3s has `forward . /etc/resolv.conf`. The CoreDNS pod uses `dnsPolicy: Default`, so its `/etc/resolv.conf` is a copy of the resolver file of the node from when the pod starts. On a Vultr node, that file is `/etc/resolv.conf`. On a DigitalOcean node, `/etc/resolv.conf` points at the `127.0.0.53` stub, so k3s gives the kubelet and CoreDNS `/run/systemd/resolve/resolv.conf` instead (probed 2026-12-18; source: k3s `pkg/agent/config/config.go`). The Corefile imports `/etc/coredns/custom/*.override` and `/etc/coredns/custom/*.server` from the `coredns-custom` ConfigMap.

```mermaid
flowchart LR
  pod["Pod"] --> cdns["CoreDNS<br/>10.43.0.10"]
  cdns -->|"svc.cluster.local"| k8s["Kubernetes Services"]
  cdns -->|"custom zones"| custom["coredns-custom<br/>(imports)"]
  cdns -->|"other names:<br/>forward . /etc/resolv.conf<br/>(copy taken at pod start)"| node["Resolvers of the node"]
  node --> pub["Public name"]
```

## Operator Device

An operator device runs the Tailscale client. MagicDNS at `100.100.100.100` resolves `<name>.<tailnet>.ts.net` and the short host names. Other names go to the resolvers of the device.

```mermaid
flowchart LR
  dev["Operator device"] --> magic["MagicDNS<br/>100.100.100.100"]
  magic -->|"names of the tailnet"| tn["Tailnet host"]
  magic -->|"other names"| up["Resolvers of the device"]
  up --> pub["Public name"]
```

## Public Names

Cloudflare is the authoritative server for the public zones. The proxied origin records of the public path are in [`public-traffic.md`](public-traffic.md).

```mermaid
flowchart LR
  user["Resolver of a user"] --> cf["Cloudflare<br/>(authoritative)"]
  cf --> rec["Proxied record"]
```

## Tailnet Names

Tailscale DNS is off on every host. `tailscale debug prefs` shows `CorpDNS` false. A host or a pod does not resolve `*.<tailnet>.ts.net`. Only the operator devices resolve them.

The file [`coredns-custom.yaml`](../../k3s/ops-o11y-vultr/cluster/coredns/coredns-custom.yaml) forwards the zone `ts.net` to `100.100.100.100`. The backoffice cluster has an equivalent zone. No consumer uses either forward today. Every scrape target resolves without a tailnet name.

## When a Host's DNS Settings Change

Each copy of the resolver list is taken when the process starts. A change at the host does not reach a running CoreDNS pod or a running container. Do these steps after a change.

1. Restart CoreDNS on each k3s cluster whose nodes had the change: `ops-o11y-vultr` for a Vultr node, `ops-backoffice-tools` for a DigitalOcean node. The pod copies the resolver file of its node again when it starts.

   ```bash
   kubectl --kubeconfig k3s/<cluster>/.kubeconfig.yaml -n kube-system rollout restart deployment/coredns
   ```

2. Create the tasks of each Swarm service again, on every Swarm node. `service update --force` recreates every task of the service, not only the tasks on the changed host. Docker sets the upstream servers when it creates a container.

   ```bash
   docker --context vultr service update --force <service>
   ```

3. Check CoreDNS from a node. Run both commands. The first shows that a public name resolves. The second shows that a cluster name resolves.

   ```bash
   dig @10.43.0.10 <public name>
   dig @10.43.0.10 <svc>.<ns>.svc.cluster.local
   ```

4. Check a container. The name resolves from inside the container.

   ```bash
   docker exec <container> getent hosts <public name>
   ```

5. Check the o11y probes and the alerts. The probes show `up`. No alert fires for a failed lookup. See [`19-o11y-alerts.md`](../runbooks/19-o11y-alerts.md).
