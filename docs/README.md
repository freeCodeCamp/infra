# freeCodeCamp infrastructure docs

Find the page for what you see, or for what you want to do.

**[Something is wrong](#something-is-wrong)** · **[I want to do a task](#i-want-to-do-a-task)** · **[I want to understand](#i-want-to-understand)**

> [!TIP]
> New here? [Set up your laptop](guides/laptop-setup.md) first. Each runbook needs it.

## Something is wrong

| You see                                          | Go to                                                                       |
| ------------------------------------------------ | --------------------------------------------------------------------------- |
| An alert in Google Chat                          | The **Runbook** button on the card, or [Alerts](runbooks/19-o11y-alerts.md) |
| A public site is down                            | [ProbeFailed](runbooks/19-o11y-alerts.md#probefailed)                       |
| Many 5xx errors                                  | [NginxHigh5xxRate](runbooks/19-o11y-alerts.md#nginxhigh5xxrate)             |
| A bad client or API release                      | [Roll back a release](runbooks/release.md#rollback)                         |
| One app on an app cluster fails                  | [Fix an app by hand](runbooks/emergency.md)                                 |
| A bad API secret                                 | [Roll back the API](runbooks/deploy-api.md#rollback)                        |
| Swarm tasks that stay `Rejected`                 | [Stray overlay device](runbooks/fix-host.md#stray-overlay-device)           |
| A host that is not on the tailnet                | [Rejoin the tailnet](runbooks/fix-host.md#rejoin-the-tailnet)               |
| A site or proxy VM is lost                       | [Set up a Vultr host](runbooks/set-up-vultr-host.md)                        |
| The Swarm manager is lost                        | [Rebuild the Swarm manager](runbooks/rebuild-swarm-manager.md)              |
| Metrics, logs or the monitoring cluster are lost | [Restore monitoring](runbooks/restore-o11y.md)                              |
| Sentry reports a missed Watchdog check-in        | [Watchdog](runbooks/19-o11y-alerts.md#watchdog)                             |

## I want to do a task

| Task                                      | Go to                                                |
| ----------------------------------------- | ---------------------------------------------------- |
| Release new API or client code            | [Release the API or a client](runbooks/release.md)   |
| Change an API secret                      | [Deploy the API](runbooks/deploy-api.md)             |
| Change a client secret, or add a language | [Deploy a client](runbooks/deploy-client.md)         |
| Change a Socrates secret                  | [Deploy Socrates](runbooks/deploy-socrates.md)       |
| Deploy the News sites                     | [Deploy News](runbooks/deploy-news.md)               |
| Change a scheduled job or a deploy hook   | [Deploy the oncall stack](runbooks/deploy-oncall.md) |
| Replace a token or a Chat webhook         | [Rotate credentials](runbooks/rotate-credentials.md) |
| Add or replace a Vultr host               | [Set up a Vultr host](runbooks/set-up-vultr-host.md) |
| Build an app cluster                      | [Build an app cluster](runbooks/build-app-cluster.md) |
| Deploy or restore Appsmith or Outline     | [Backoffice tools](runbooks/backoffice.md)           |
| Add, change or silence an alert           | [Alerting](guides/alerting.md)                       |
| Start Flux on a new app cluster           | [Start Flux](runbooks/start-flux.md)                 |

## I want to understand

```mermaid
flowchart LR
  users["Users"] --> cf["Cloudflare"]
  cf --> pxy["NGINX proxies"]
  pxy --> swarm["Docker Swarm<br/>API, clients, News, Socrates"]
  gha["GitHub Actions"] -->|"new code"| swarm
  you["You"] -->|"secrets and stack files"| swarm
  swarm -.->|"logs and metrics"| o11y["Monitoring"]
  pxy -.->|"logs and metrics"| o11y
  o11y -->|"alerts"| chat["Google Chat"]
```

| Guide: how to work with it                   | Architecture: how it fits together                 |
| -------------------------------------------- | -------------------------------------------------- |
| [Set up your laptop](guides/laptop-setup.md) | [Public traffic](architecture/public-traffic.md)   |
| [Secrets](guides/secrets.md)                 | [Private network](architecture/private-network.md) |
| [Swarm and its stacks](guides/swarm.md)      | [DNS](architecture/dns.md)                         |
| [Oncall stack](guides/oncall.md)             | [Clusters](architecture/clusters.md)               |
| [Ansible plays](guides/ansible.md)           | [Data flows](architecture/data-flows.md)           |
| [Alerting](guides/alerting.md)               |                                                    |

To write or change a page, read the [writing rules](GUIDELINES.md).
