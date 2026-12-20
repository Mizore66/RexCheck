output "static_ip" {
  description = "Point the Cloudflare A record at this address."
  value       = aws_lightsail_static_ip.app.ip_address
}

output "ssh" {
  description = "SSH command for the instance."
  value = (
    var.ssh_public_key_path != null
    ? "ssh -i ${trimsuffix(pathexpand(var.ssh_public_key_path), ".pub")} ubuntu@${aws_lightsail_static_ip.app.ip_address}"
    : "ssh -i ~/.ssh/LightsailDefaultKey-${var.region}.pem ubuntu@${aws_lightsail_static_ip.app.ip_address}"
  )
}
