mock_provider "vultr" {}

variables {
  state_passphrase = "test-only-passphrase-of-32-characters"
  snapshot_id      = "test-snapshot"
}

run "the_six_nodes_of_tst" {
  command = plan

  assert {
    condition = jsonencode(local.nodes) == jsonencode({
      "tst-vm-ctl-1" = { firewall_group = "vultr-k3s", plan = "vc2-2c-4gb", role = "ctl" }
      "tst-vm-ctl-2" = { firewall_group = "vultr-k3s", plan = "vc2-2c-4gb", role = "ctl" }
      "tst-vm-ctl-3" = { firewall_group = "vultr-k3s", plan = "vc2-2c-4gb", role = "ctl" }
      "tst-vm-wkr-1" = { firewall_group = "vultr-k3s", plan = "vc2-6c-16gb", role = "wkr" }
      "tst-vm-wkr-2" = { firewall_group = "vultr-k3s", plan = "vc2-6c-16gb", role = "wkr" }
      "tst-vm-wkr-3" = { firewall_group = "vultr-k3s", plan = "vc2-6c-16gb", role = "wkr" }
    })
    error_message = "The tst cluster must be its own 3 control servers and 3 workers, all in vultr-k3s."
  }

  assert {
    condition     = toset(keys(module.fleet.nodes)) == toset(keys(local.nodes))
    error_message = "The fleet must make exactly the listed nodes."
  }
}
