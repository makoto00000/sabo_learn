# The app: the API (api/) and the screens (frontend/app/) in one Worker. The same shape as error-receiver in main.tf.

# The id of our app at Google. It is not a secret. While it is empty, the API lets nobody log in.
variable "google_client_id" {
  type    = string
  default = ""
}

locals {
  api_source = "${path.module}/../api"
  screens    = "${path.module}/../frontend/app/dist"
}

# plan.sh stops a plan that would delete this.
resource "cloudflare_d1_database" "api" {
  account_id            = var.account_id
  name                  = "sabo-learn"
  primary_location_hint = "apac"
  read_replication      = { mode = "disabled" }
}

resource "terraform_data" "api_tables" {
  triggers_replace = [
    cloudflare_d1_database.api.id,
    { for f in fileset("${local.api_source}/migrations", "*.sql") : f => filesha256("${local.api_source}/migrations/${f}") },
  ]

  provisioner "local-exec" {
    command = "${path.module}/migrate.sh api sabo-learn ${cloudflare_d1_database.api.id}"
  }
}

resource "cloudflare_worker" "api" {
  account_id = var.account_id
  name       = "sabo-learn-api"
  subdomain  = { enabled = true, previews_enabled = false }

  # When everything is destroyed, the API goes before what it uses.
  depends_on = [cloudflare_d1_database.api, cloudflare_worker.error_receiver]
}

resource "cloudflare_worker_version" "api" {
  account_id         = var.account_id
  worker_id          = cloudflare_worker.api.id
  compatibility_date = regex("\"compatibility_date\": \"([0-9-]+)\"", file("${local.api_source}/wrangler.jsonc"))[0]
  main_module        = "index.js"

  modules = [{
    name         = "index.js"
    content_type = "application/javascript+module"
    content_file = "${local.api_source}/dist/index.js"
  }]

  # npm run build in frontend/app. Only /api/* runs the Worker: the files are free and have no limit of requests.
  # An address that is not a file gets index.html, and the screen for it is chosen in the browser.
  # So a file that a deploy removed gets index.html too. Do not have browsers keep /assets/ for long: they would keep that.
  assets = {
    directory = local.screens
    config = {
      not_found_handling = "single-page-application"
      run_worker_first   = ["/api/*"]
    }
  }

  bindings = [
    { type = "d1", name = "DB", id = cloudflare_d1_database.api.id },
    { type = "plain_text", name = "GOOGLE_CLIENT_ID", text = var.google_client_id },
    # The API gives its errors to error-receiver directly, so there is no key for it (Reports in error-receiver/src/index.ts).
    { type = "service", name = "ERRORS", service = cloudflare_worker.error_receiver.name, entrypoint = "Reports" },
  ]

  # Cloudflare refuses a binding to something that is not live yet.
  depends_on = [terraform_data.api_tables, cloudflare_workers_deployment.error_receiver]

  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_workers_deployment" "api" {
  account_id  = var.account_id
  script_name = cloudflare_worker.api.name
  strategy    = "percentage"
  versions    = [{ percentage = 100, version_id = cloudflare_worker_version.api.id }]
}

# Not for the public log
output "api_address" {
  value     = cloudflare_worker.api.subdomain.url
  sensitive = true
}
