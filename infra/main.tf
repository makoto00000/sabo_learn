# Everything that runs in Cloudflare for this project: error-receiver here, and the API in api.tf. .github/workflows/cloudflare_deploy.yml applies and destroys it.
# What Terraform itself needs, such as the bucket for its state, is made by setup.sh.
terraform {
  required_version = ">= 1.10"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.30"
    }
  }

  # R2 speaks the S3 protocol. Its address has the account id in it and comes from AWS_ENDPOINT_URL_S3.
  backend "s3" {
    bucket                      = "sabo-learn-tfstate"
    key                         = "terraform.tfstate"
    region                      = "auto"
    use_lockfile                = true
    use_path_style              = true
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
  }
}

variable "account_id" {
  type      = string
  sensitive = true
}

# The state file keeps what is given here, so these are the SHA-256 of the keys and not the keys.
variable "ingest_key_sha256" {
  type = string
  validation {
    condition     = can(regex("^[0-9a-f]{64}$", var.ingest_key_sha256))
    error_message = "It must be a SHA-256 in hex."
  }
}

variable "read_key_sha256" {
  type = string
  validation {
    condition     = can(regex("^[0-9a-f]{64}$", var.read_key_sha256)) && var.read_key_sha256 != var.ingest_key_sha256
    error_message = "It must be a SHA-256 in hex, and not that of the key for sending."
  }
}

locals {
  source = "${path.module}/../error-receiver"
}

# plan.sh stops a plan that would delete this.
resource "cloudflare_d1_database" "error_receiver" {
  account_id            = var.account_id
  name                  = "error-receiver"
  primary_location_hint = "apac"
  read_replication      = { mode = "disabled" }
}

# The tables. A new file in migrations/ runs before the code that needs it goes live.
resource "terraform_data" "tables" {
  triggers_replace = [
    cloudflare_d1_database.error_receiver.id,
    { for f in fileset("${local.source}/migrations", "*.sql") : f => filesha256("${local.source}/migrations/${f}") },
  ]

  provisioner "local-exec" {
    command = "${path.module}/migrate.sh error-receiver error-receiver ${cloudflare_d1_database.error_receiver.id}"
  }
}

resource "cloudflare_worker" "error_receiver" {
  account_id = var.account_id
  name       = "error-receiver"
  subdomain  = { enabled = true, previews_enabled = false }

  # When everything is destroyed, the Worker goes before the database it uses.
  depends_on = [cloudflare_d1_database.error_receiver]
}

resource "cloudflare_worker_version" "error_receiver" {
  account_id         = var.account_id
  worker_id          = cloudflare_worker.error_receiver.id
  compatibility_date = regex("\"compatibility_date\": \"([0-9-]+)\"", file("${local.source}/wrangler.jsonc"))[0]
  main_module        = "index.js"

  # npm run build
  modules = [{
    name         = "index.js"
    content_type = "application/javascript+module"
    content_file = "${local.source}/dist/index.js"
  }]

  bindings = [
    { type = "d1", name = "DB", id = cloudflare_d1_database.error_receiver.id },
    { type = "plain_text", name = "INGEST_KEY_SHA256", text = var.ingest_key_sha256 },
    { type = "plain_text", name = "READ_KEY_SHA256", text = var.read_key_sha256 },
  ]

  depends_on = [terraform_data.tables]

  # The old version stays live until the new one is.
  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_workers_deployment" "error_receiver" {
  account_id  = var.account_id
  script_name = cloudflare_worker.error_receiver.name
  strategy    = "percentage"
  versions    = [{ percentage = 100, version_id = cloudflare_worker_version.error_receiver.id }]
}

# Not for the public log
output "error_receiver_address" {
  value     = cloudflare_worker.error_receiver.subdomain.url
  sensitive = true
}
