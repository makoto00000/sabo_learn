# What Cloudflare keeps for this project. The Worker's code, its tables and its keys are not here:
# wrangler deploys them (.github/workflows/cloudflare_deploy.yml), so that no key ends up in the state file.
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

resource "cloudflare_d1_database" "error_receiver" {
  account_id            = var.account_id
  name                  = "error-receiver"
  primary_location_hint = "apac"
  read_replication      = { mode = "disabled" }

  # Replacing a database deletes what is in it. This does not help when the whole block is removed.
  lifecycle {
    prevent_destroy = true
  }
}

output "error_receiver_database_id" {
  value = cloudflare_d1_database.error_receiver.id
}
