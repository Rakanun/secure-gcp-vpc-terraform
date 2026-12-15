variable "project_id" {
  description = "Google Cloud project ID."
  type        = string
}

variable "region" {
  description = "Primary GCP region."
  type        = string
  default     = "me-central2"
}

variable "zone" {
  description = "Primary GCP zone."
  type        = string
  default     = "me-central2-a"
}

variable "vpc_name" {
  description = "Name of the custom VPC."
  type        = string
  default     = "secure-vpc"
}

variable "management_subnet_cidr" {
  description = "CIDR for the management subnet."
  type        = string
  default     = "10.10.10.0/24"

  validation {
    condition     = can(cidrnetmask(var.management_subnet_cidr))
    error_message = "Provide an IPv4 CIDR for the management subnet."
  }
}

variable "workload_subnet_cidr" {
  description = "CIDR for the private workload subnet."
  type        = string
  default     = "10.10.20.0/24"

  validation {
    condition     = can(cidrnetmask(var.workload_subnet_cidr))
    error_message = "Provide an IPv4 CIDR for the workload subnet."
  }
}

variable "flow_sampling" {
  description = "Fraction of aggregated VPC flow records retained on both subnets."
  type        = number
  default     = 0.5
  nullable    = false

  validation {
    condition     = var.flow_sampling > 0 && var.flow_sampling <= 1
    error_message = "Choose a sampling fraction greater than zero and at most one."
  }
}

variable "machine_type" {
  description = "Compute Engine machine type."
  type        = string
  default     = "e2-micro"
}
