# One Lightsail instance running the docker compose stack, a static IP, and a
# firewall that only opens SSH, HTTP and HTTPS. Nothing else is managed here:
# DNS lives in Cloudflare and app secrets are copied onto the box by hand.

resource "aws_lightsail_key_pair" "deploy" {
  name       = "${var.name}-deploy"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

resource "aws_lightsail_instance" "app" {
  name              = var.name
  availability_zone = var.availability_zone
  blueprint_id      = var.blueprint_id
  bundle_id         = var.bundle_id
  key_pair_name     = aws_lightsail_key_pair.deploy.name

  # Runs once, as root, on first boot. Installs Docker, adds swap, clones the
  # repo and installs the systemd unit. It holds no secrets.
  user_data = templatefile("${path.module}/../first-boot.sh", {
    repo_url = var.repo_url
    repo_ref = var.repo_ref
  })

  tags = {
    app = var.name
  }

  lifecycle {
    # Changing the first-boot script must not replace a running server.
    ignore_changes = [user_data]
  }
}

resource "aws_lightsail_static_ip" "app" {
  name = "${var.name}-ip"
}

resource "aws_lightsail_static_ip_attachment" "app" {
  static_ip_name = aws_lightsail_static_ip.app.name
  instance_name  = aws_lightsail_instance.app.name
}

# Replaces Lightsail's default firewall rules (22 and 80) with exactly these.
resource "aws_lightsail_instance_public_ports" "app" {
  instance_name = aws_lightsail_instance.app.name

  port_info {
    protocol  = "tcp"
    from_port = 22
    to_port   = 22
    cidrs     = var.ssh_cidrs
  }

  port_info {
    protocol  = "tcp"
    from_port = 80
    to_port   = 80
    cidrs     = ["0.0.0.0/0"]
  }

  port_info {
    protocol  = "tcp"
    from_port = 443
    to_port   = 443
    cidrs     = ["0.0.0.0/0"]
  }
}
