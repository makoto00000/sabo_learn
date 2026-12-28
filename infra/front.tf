# The screens of the app (frontend/app/), built into a Worker by OpenNext. The same shape as error-receiver in main.tf.
# Nobody can log in here yet: that needs NEXTAUTH_SECRET and Google's secret, and the state file would keep them.

locals {
  front_source = "${path.module}/../frontend/app"
  front_config = jsondecode(file("${local.front_source}/wrangler.jsonc"))
}

resource "cloudflare_worker" "front" {
  account_id = var.account_id
  name       = local.front_config.name
  subdomain  = { enabled = true, previews_enabled = false }
}

resource "cloudflare_worker_version" "front" {
  account_id          = var.account_id
  worker_id           = cloudflare_worker.front.id
  compatibility_date  = local.front_config.compatibility_date
  compatibility_flags = local.front_config.compatibility_flags
  main_module         = "worker.js"

  # npm run build:cloudflare. The result differs a little each time, so every deploy replaces this version.
  modules = [{
    name         = "worker.js"
    content_type = "application/javascript+module"
    content_file = "${local.front_source}/dist/worker.js"
  }]
  assets = { directory = "${local.front_source}/.open-next/assets" }

  bindings = [
    { type = "assets", name = "ASSETS" },
    { type = "images", name = "IMAGES" },
    { type = "plain_text", name = "API_URL", text = "https://${trimprefix(cloudflare_worker.api.subdomain.url, "https://")}" },
  ]

  # The screens call the API as soon as they are live.
  depends_on = [cloudflare_workers_deployment.api]

  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_workers_deployment" "front" {
  account_id  = var.account_id
  script_name = cloudflare_worker.front.name
  strategy    = "percentage"
  versions    = [{ percentage = 100, version_id = cloudflare_worker_version.front.id }]
}

# Not for the public log
output "front_address" {
  value     = cloudflare_worker.front.subdomain.url
  sensitive = true
}
