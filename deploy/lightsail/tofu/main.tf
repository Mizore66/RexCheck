# One Lightsail instance running the docker compose stack, a static IP, and a
# firewall that only opens SSH, HTTP and HTTPS. Nothing else is managed here:
# DNS lives in Cloudflare and app secrets are copied onto the box by hand.
#
# With adopt_existing = true (the default) these resources already exist and
# imports.tf brings them into state; the values below match them exactly, so
# the first plan imports them and changes nothing.

locals {
  own_key_pair = var.ssh_public_key_path != null
  # Lightsail opens IPv6 alongside IPv4 on dualstack instances; keep it that way.
  ipv6_cidrs = var.ip_address_type == "dualstack" ? ["::/0"] : []
}

# Only for a fresh build that brings its own key. The live server uses the
# region's LightsailDefaultKeyPair.
resource "aws_lightsail_key_pair" "deploy" {
  count      = local.own_key_pair ? 1 : 0
  name       = "${var.name}-deploy"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

resource "aws_lightsail_instance" "app" {
  name              = var.name
  availability_zone = var.availability_zone
  blueprint_id      = var.blueprint_id
  bundle_id         = var.bundle_id
  ip_address_type   = var.ip_address_type
  key_pair_name     = local.own_key_pair ? aws_lightsail_key_pair.deploy[0].name : var.key_pair_name

  # Runs once, as root, on a fresh instance's first boot: swap, Docker, clone,
  # systemd unit. No secrets. The adopted server was created without it; run
  # its steps by hand (DEPLOY.md, "Existing server").
  user_data = var.adopt_existing ? null : templatefile("${path.module}/../first-boot.sh", {
    repo_url = var.repo_url
    repo_ref = var.repo_ref
  })

  tags = var.tags

  lifecycle {
    # user_data and the key pair only matter at creation. Changing either
    # forces a new instance, so never let them replace a running server.
    ignore_changes = [user_data, key_pair_name]
  }
}

resource "aws_lightsail_static_ip" "app" {
  name = "${var.name}-ip"
}

resource "aws_lightsail_static_ip_attachment" "app" {
  static_ip_name = aws_lightsail_static_ip.app.name
  instance_name  = aws_lightsail_instance.app.name
}

# The whole firewall: exactly these rules, IPv4 and (on dualstack) IPv6. SSH
# over IPv6 stays open only while ssh_cidrs is left wide open.
resource "aws_lightsail_instance_public_ports" "app" {
  instance_name = aws_lightsail_instance.app.name

  port_info {
    protocol   = "tcp"
    from_port  = 22
    to_port    = 22
    cidrs      = var.ssh_cidrs
    ipv6_cidrs = contains(var.ssh_cidrs, "0.0.0.0/0") ? local.ipv6_cidrs : []
  }

  port_info {
    protocol   = "tcp"
    from_port  = 80
    to_port    = 80
    cidrs      = ["0.0.0.0/0"]
    ipv6_cidrs = local.ipv6_cidrs
  }

  port_info {
    protocol   = "tcp"
    from_port  = 443
    to_port    = 443
    cidrs      = ["0.0.0.0/0"]
    ipv6_cidrs = local.ipv6_cidrs
  }
}
