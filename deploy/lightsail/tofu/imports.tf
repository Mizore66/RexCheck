# Adopt the resources that were created through the AWS API (ap-southeast-1):
#   instance "rexcheck" and static IP "rexcheck-ip" (52.76.145.156) attached to it.
#
# The firewall (aws_lightsail_instance_public_ports) has no import support in
# the AWS provider. The first apply "creates" it instead, which writes the same
# three rules (tcp 22, 80, 443) over the ones already there.
#
# After the first apply they are in state and these blocks do nothing. For a
# fresh build set adopt_existing = false and they are skipped.
# Needs OpenTofu 1.7 or later (for_each on import blocks) and AWS provider 6.x (static IP import).

locals {
  adopt = var.adopt_existing ? toset([var.name]) : toset([])
}

import {
  for_each = local.adopt
  to       = aws_lightsail_instance.app
  id       = each.value
}

import {
  for_each = local.adopt
  to       = aws_lightsail_static_ip.app
  id       = "${each.value}-ip"
}

import {
  for_each = local.adopt
  to       = aws_lightsail_static_ip_attachment.app
  id       = "${each.value}-ip"
}

