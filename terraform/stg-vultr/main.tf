locals {
  env  = "stg"
  plan = "vc2-2c-4gb"

  counts = { pxy = 3, api = 3, soc = 3, nws = 3 }

  role_nodes = merge([
    for role, count in local.counts : {
      for n in range(1, count + 1) : "${local.env}-vm-${role}-${n}" => {
        role           = role
        plan           = local.plan
        firewall_group = role == "pxy" ? "vultr-pxy" : "vultr-base"
      }
    }
  ]...)

  web_nodes = {
    for n in range(1, 4) : "${local.env}-vm-web-${n}" => {
      role           = "web"
      plan           = "vc2-4c-8gb"
      firewall_group = "vultr-base"
    }
  }
}

module "fleet" {
  source = "../modules/vultr-fleet"

  nodes         = merge(local.role_nodes, local.web_nodes)
  snapshot_id   = var.snapshot_id
  ssh_key_names = var.ssh_key_names
}
