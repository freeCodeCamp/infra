locals {
  env = "tst"

  plans = {
    ctl = "vc2-2c-4gb"
    wkr = "vc2-6c-16gb"
  }

  nodes = merge([
    for role, plan in local.plans : {
      for n in range(1, 4) : "${local.env}-vm-${role}-${n}" => {
        role           = role
        plan           = plan
        firewall_group = "vultr-k3s"
      }
    }
  ]...)
}

module "fleet" {
  source = "../modules/vultr-fleet"

  nodes         = local.nodes
  snapshot_id   = var.snapshot_id
  ssh_key_names = var.ssh_key_names
}
