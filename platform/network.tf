# Private VPC networking for Cloud SQL + Cloud Run Direct VPC Egress (gen2).
#
# Why this design (see README.md):
# - Cloud SQL runs with ipv4_enabled = false (no public IP address at all), connected via Private Service Access.
# - Cloud Run services and jobs (gen2) attach directly to google_compute_subnetwork.serverless using Direct VPC Egress
#   with egress = "PRIVATE_RANGES_ONLY". Private 10.x traffic goes straight to Cloud SQL; outbound HTTPS to public
#   Google/Anthropic APIs uses Cloud Run's default internet path.
# - Cost is $0.00/month: no Serverless VPC Access connector (~$15+/mo) and no Cloud NAT (~$32+/mo).

resource "google_compute_network" "main" {
  name                    = "grocery-hub-${var.environment}-vpc"
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"
  depends_on              = [google_project_service.apis]
}

resource "google_compute_subnetwork" "serverless" {
  name                     = "grocery-hub-${var.environment}-serverless"
  ip_cidr_range            = "10.10.0.0/24"
  region                   = var.region
  network                  = google_compute_network.main.id
  private_ip_google_access = true
}

resource "google_compute_global_address" "private_service_range" {
  name          = "grocery-hub-${var.environment}-sql-psa"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 16
  network       = google_compute_network.main.id
}

resource "google_service_networking_connection" "private_vpc_connection" {
  network                 = google_compute_network.main.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_service_range.name]
  depends_on              = [google_project_service.apis]
}

