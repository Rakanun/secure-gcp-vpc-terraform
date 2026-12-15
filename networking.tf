locals {
  # Compare the two network addresses at the shorter prefix to catch containment.
  subnet_cidrs  = [var.management_subnet_cidr, var.workload_subnet_cidr]
  common_prefix = min([for cidr in local.subnet_cidrs : tonumber(split("/", cidr)[1])]...)
  networks      = [for cidr in local.subnet_cidrs : cidrhost("${split("/", cidr)[0]}/${local.common_prefix}", 0)]
}

resource "google_compute_network" "main" {
  name                    = var.vpc_name
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"

  lifecycle {
    precondition {
      condition     = local.networks[0] != local.networks[1]
      error_message = "Management and workload IPv4 ranges must not overlap."
    }
  }

  depends_on = [google_project_service.required]
}

resource "google_compute_subnetwork" "management" {
  name                     = "management-subnet"
  ip_cidr_range            = var.management_subnet_cidr
  region                   = var.region
  network                  = google_compute_network.main.id
  private_ip_google_access = true

  log_config {
    aggregation_interval = "INTERVAL_5_SEC"
    flow_sampling        = var.flow_sampling
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

resource "google_compute_subnetwork" "workload" {
  name                     = "private-workload-subnet"
  ip_cidr_range            = var.workload_subnet_cidr
  region                   = var.region
  network                  = google_compute_network.main.id
  private_ip_google_access = true

  log_config {
    aggregation_interval = "INTERVAL_5_SEC"
    flow_sampling        = var.flow_sampling
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

resource "google_compute_router" "nat_router" {
  name    = "secure-vpc-router"
  region  = var.region
  network = google_compute_network.main.id
}

resource "google_compute_router_nat" "nat" {
  name                               = "secure-vpc-nat"
  router                             = google_compute_router.nat_router.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  # Preserve both documented paths. New subnets and secondary ranges must opt in.
  subnetwork {
    name                    = google_compute_subnetwork.management.id
    source_ip_ranges_to_nat = ["PRIMARY_IP_RANGE"]
  }

  subnetwork {
    name                    = google_compute_subnetwork.workload.id
    source_ip_ranges_to_nat = ["PRIMARY_IP_RANGE"]
  }

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}
