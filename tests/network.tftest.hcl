mock_provider "google" {
  override_during = plan

  override_resource {
    target = google_compute_subnetwork.management
    values = { id = "projects/network-test/regions/me-central2/subnetworks/management-subnet" }
  }

  override_resource {
    target = google_compute_subnetwork.workload
    values = { id = "projects/network-test/regions/me-central2/subnetworks/private-workload-subnet" }
  }

  mock_resource "google_service_account" {
    defaults = {
      email = "secure-vm-sa@network-test.iam.gserviceaccount.com"
    }
  }
}

variables {
  project_id = "network-test"
}

run "private_network" {
  command = plan

  assert {
    condition = (
      length(google_compute_instance.private_vm.network_interface) == 1 &&
      length(google_compute_instance.private_vm.network_interface[0].access_config) == 0 &&
      length(google_compute_instance.private_vm.network_interface[0].ipv6_access_config) == 0 &&
      google_compute_instance.private_vm.network_interface[0].subnetwork == google_compute_subnetwork.workload.id &&
      google_compute_instance.private_vm.metadata["enable-oslogin"] == "TRUE"
    )
    error_message = "Keep one private workload interface and enable OS Login."
  }

  assert {
    condition = (
      google_compute_firewall.allow_iap_ssh.direction == "INGRESS" &&
      google_compute_firewall.allow_iap_ssh.network == google_compute_network.main.name &&
      length(coalesce(google_compute_firewall.allow_iap_ssh.source_tags, toset([]))) == 0 &&
      length(coalesce(google_compute_firewall.allow_iap_ssh.source_service_accounts, toset([]))) == 0 &&
      one(google_compute_firewall.allow_iap_ssh.source_ranges) == "35.235.240.0/20" &&
      one(google_compute_firewall.allow_iap_ssh.target_service_accounts) == google_compute_instance.private_vm.service_account[0].email &&
      one(google_compute_firewall.allow_iap_ssh.allow).protocol == "tcp" &&
      one(one(google_compute_firewall.allow_iap_ssh.allow).ports) == "22"
    )
    error_message = "Restrict IAP ingress to TCP 22 on the workload identity."
  }

  assert {
    condition = (
      google_compute_router_nat.nat.source_subnetwork_ip_ranges_to_nat == "LIST_OF_SUBNETWORKS" &&
      toset([for s in google_compute_router_nat.nat.subnetwork : s.name]) == toset([
        google_compute_subnetwork.management.id, google_compute_subnetwork.workload.id
      ]) &&
      alltrue([for s in google_compute_router_nat.nat.subnetwork : one(s.source_ip_ranges_to_nat) == "PRIMARY_IP_RANGE"])
    )
    error_message = "NAT must cover only the two declared primary ranges."
  }
}

run "adjacent_ranges" {
  command = plan
  variables {
    management_subnet_cidr = "10.10.10.0/25"
    workload_subnet_cidr   = "10.10.10.128/25"
    flow_sampling          = 0.1
  }
  assert {
    condition = (
      google_compute_subnetwork.management.log_config[0].flow_sampling == 0.1 &&
      google_compute_subnetwork.workload.log_config[0].flow_sampling == 0.1
    )
    error_message = "Both subnets must use the configured flow sampling fraction."
  }
}

run "mismatched_zone" {
  command = plan
  variables {
    zone = "us-central1-a"
  }
  expect_failures = [google_compute_instance.private_vm]
}

run "nested_ranges" {
  command = plan
  variables {
    workload_subnet_cidr = "10.10.10.128/25"
  }
  expect_failures = [google_compute_network.main]
}

run "invalid_cidr" {
  command = plan
  variables {
    management_subnet_cidr = "invalid"
  }
  expect_failures = [var.management_subnet_cidr]
}

run "invalid_sampling" {
  command = plan
  variables {
    flow_sampling = 1.1
  }
  expect_failures = [var.flow_sampling]
}
