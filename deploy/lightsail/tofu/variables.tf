variable "region" {
  description = "Lightsail region. ap-southeast-5 is Asia Pacific (Malaysia); it is an opt-in region, so enable it in the AWS account first."
  type        = string
  default     = "ap-southeast-5"
}

variable "availability_zone" {
  description = "Availability zone inside the region."
  type        = string
  default     = "ap-southeast-5a"
}

variable "name" {
  description = "Name prefix for every Lightsail resource."
  type        = string
  default     = "rexcheck"
}

variable "bundle_id" {
  description = "Instance plan. Check the ids with: aws lightsail get-bundles --region ap-southeast-5. The $12 plan (2 GB) is small_3_0 in most regions; medium_3_0 is the $24 plan (4 GB)."
  type        = string
  default     = "small_3_0"
}

variable "blueprint_id" {
  description = "Operating system image. Check with: aws lightsail get-blueprints --region ap-southeast-5."
  type        = string
  default     = "ubuntu_24_04"
}

variable "ssh_public_key_path" {
  description = "Path to the public half of the SSH key you will log in with. Only the public key is sent to AWS."
  type        = string
  default     = "~/.ssh/rexcheck_lightsail.pub"
}

variable "ssh_cidrs" {
  description = "Addresses allowed to reach port 22. Narrow this to your own IP (x.x.x.x/32) if it is stable."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "repo_url" {
  description = "Git repository the instance clones on first boot."
  type        = string
  default     = "https://github.com/Mizore66/RexCheck.git"
}

variable "repo_ref" {
  description = "Branch or tag the instance checks out on first boot."
  type        = string
  default     = "master"
}
