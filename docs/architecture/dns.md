# DNS

How a name resolves on a host, in a container, in a pod and on your laptop.

```mermaid
flowchart LR
  laptop["Your laptop"] --> magic["Tailscale DNS<br/>100.100.100.100"]
  magic -->|"tailnet names"| tailnet["Tailnet hosts"]
  magic -->|"other names"| public

  container["Container"] --> docker["Docker DNS<br/>127.0.0.11"]
  docker -->|"service names"| overlay["Swarm services"]
  docker -->|"other names"| host

  pod["Pod"] --> coredns["CoreDNS<br/>10.43.0.10"]
  coredns -->|"cluster names"| k8s["Kubernetes Services"]
  coredns -->|"other names"| host

  host["DNS servers of the host<br/>(Vultr or DigitalOcean)"] --> public["Public DNS.<br/>Cloudflare answers<br/>for our zones"]
```

## When a change takes effect

Docker and CoreDNS copy the DNS servers of the host when they start. They do not see a later change.

| Layer | Reads its DNS servers from | Uses a change |
| --- | --- | --- |
| Vultr host | `/etc/resolv.conf`, a plain file | At once |
| DigitalOcean host | `systemd-resolved` | At once |
| Container | The host, when Docker creates the container | After you recreate the container |
| Pod | The node, when the CoreDNS pod starts | After you restart CoreDNS |
| Your laptop | The Tailscale client | At once |
| Public name | The Cloudflare zone | After the TTL of the record |

After a change on a host, do [Refresh DNS](../runbooks/fix-host.md#refresh-dns).

## Limits

- **Hosts, containers and pods do not use tailnet names.** Tailscale DNS is off on every host. Use a tailnet name only on your laptop.
- CoreDNS on both clusters sends `ts.net` names to Tailscale, but nothing uses this today. For monitoring, it is in [`coredns-custom.yaml`](../../k3s/ops-o11y-vultr/cluster/coredns/coredns-custom.yaml).
- To add a zone to CoreDNS, add a `*.server` key to the `coredns-custom` ConfigMap.
- On a DigitalOcean node, `/etc/resolv.conf` shows only `127.0.0.53`. The real servers are in `/run/systemd/resolve/resolv.conf`.
- The public records of the sites are in a private repository: [Public traffic](public-traffic.md#where-each-part-is-defined).
