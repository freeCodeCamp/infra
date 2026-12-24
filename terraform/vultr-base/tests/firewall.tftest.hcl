mock_provider "vultr" {}

variables {
  state_passphrase = "test-only-passphrase-of-32-characters"
  vpc_cidr         = "192.0.2.0/24"
}

run "base_and_proxy_rules_stay" {
  command = plan

  assert {
    condition = jsonencode({
      for key, rule in vultr_firewall_rule.this : key => [
        rule.protocol, rule.port, rule.ip_type, rule.subnet, rule.subnet_size, local.firewall_rules[key].source, rule.notes,
      ] if !startswith(key, "k3s/")
      }) == jsonencode({
      "base/ssh-v4"     = ["tcp", "22", "v4", "0.0.0.0", 0, null, "base/ssh-v4"]
      "base/ssh-v6"     = ["tcp", "22", "v6", "::", 0, null, "base/ssh-v6"]
      "base/vpc-tcp"    = ["tcp", "1:65535", "v4", "192.0.2.0", 24, null, "base/vpc-tcp"]
      "base/vpc-udp"    = ["udp", "1:65535", "v4", "192.0.2.0", 24, null, "base/vpc-udp"]
      "pxy/http-cf-v4"  = ["tcp", "80", "v4", "0.0.0.0", 0, "cloudflare", "pxy/http-cf-v4"]
      "pxy/http-cf-v6"  = ["tcp", "80", "v6", "::", 0, "cloudflare", "pxy/http-cf-v6"]
      "pxy/https-cf-v4" = ["tcp", "443", "v4", "0.0.0.0", 0, "cloudflare", "pxy/https-cf-v4"]
      "pxy/https-cf-v6" = ["tcp", "443", "v6", "::", 0, "cloudflare", "pxy/https-cf-v6"]
      "pxy/ssh-v4"      = ["tcp", "22", "v4", "0.0.0.0", 0, null, "pxy/ssh-v4"]
      "pxy/ssh-v6"      = ["tcp", "22", "v6", "::", 0, null, "pxy/ssh-v6"]
      "pxy/vpc-tcp"     = ["tcp", "1:65535", "v4", "192.0.2.0", 24, null, "pxy/vpc-tcp"]
      "pxy/vpc-udp"     = ["udp", "1:65535", "v4", "192.0.2.0", 24, null, "pxy/vpc-udp"]
    })
    error_message = "A rule of the base or pxy group differs from the live rules."
  }
}

run "k3s_opens_only_the_vpc" {
  command = plan

  assert {
    condition = toset([for key, rule in vultr_firewall_rule.this : key if startswith(key, "k3s/")]) == toset([
      "k3s/vpc-tcp", "k3s/vpc-udp",
    ])
    error_message = "The k3s group must hold the two VPC rules only."
  }

  assert {
    condition = alltrue([
      for key, rule in vultr_firewall_rule.this :
      rule.ip_type == "v4" && rule.subnet == "192.0.2.0" && rule.subnet_size == 24
      if startswith(key, "k3s/")
    ])
    error_message = "A k3s rule accepts traffic from outside the VPC."
  }

  assert {
    condition     = vultr_firewall_group.k3s.description == "vultr-k3s"
    error_message = "The cluster folders find the group by the description vultr-k3s."
  }
}
