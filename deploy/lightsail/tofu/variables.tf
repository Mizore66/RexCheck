variable "region" {
  description = "Lightsail region. The live server is in ap-southeast-1 (Singapore). For a fresh build in Malaysia use ap-southeast-5, an opt-in region that has to be enabled in the account first."
  type        = string
  default     = "ap-southeast-1"
}

variable "availability_zone" {
  description = "Availability zone inside the region. Changing it replaces the instance."
  type        = string
  default     = "ap-southeast-1a"
}

variable "adopt_existing" {
  description = "true: import the instance, static IP, attachment and firewall that already exist (see imports.tf) instead of creating them. false: create everything from scratch."
  type        = bool
  default     = true
}

variable "name" {
  description = "Instance name. The static IP is \"<name>-ip\"."
  type        = string
  default     = "rexcheck"
}

variable "tags" {
  description = "Tags on the instance."
  type        = map(string)
  default     = { project = "rexcheck" }
}

variable "bundle_id" {
  description = "Instance plan. small_3_0 is the $12 plan (2 GB), medium_3_0 the $24 plan (4 GB). Check with: aws lightsail get-bundles --region <region>. Changing it replaces the instance."
  type        = string
  default     = "small_3_0"
}

variable "blueprint_id" {
  description = "Operating system image. Check with: aws lightsail get-blueprints --region <region>. Changing it replaces the instance."
  type        = string
  default     = "ubuntu_24_04"
}

variable "ip_address_type" {
  description = "dualstack (IPv4 and IPv6) or ipv4. Lightsail's default is dualstack."
  type        = string
  default     = "dualstack"
}

variable "key_pair_name" {
  description = "Existing Lightsail key pair for SSH. LightsailDefaultKeyPair is the region's default key, downloadable from the Lightsail console (Account > SSH keys). Ignored when ssh_public_key_path is set."
  type        = string
  default     = "LightsailDefaultKeyPair"
}

variable "ssh_public_key_path" {
  description = "Optional, for a fresh build: path to your own public key, e.g. ~/.ssh/rexcheck_lightsail.pub. When set, a \"<name>-deploy\" key pair is created and used instead of key_pair_name. Only the public key is sent to AWS."
  type        = string
  default     = null
}

variable "ssh_cidrs" {
  description = "Addresses allowed to reach port 22. Narrow this to your own IP (x.x.x.x/32) if it is stable. Note that Lightsail's browser SSH also connects over port 22."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "repo_url" {
  description = "Git repository a fresh instance clones on first boot."
  type        = string
  default     = "https://github.com/Mizore66/RexCheck.git"
}

variable "repo_ref" {
  description = "Branch or tag a fresh instance checks out on first boot."
  type        = string
  default     = "master"
}
