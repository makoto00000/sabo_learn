require_relative 'boot'

require 'rails/all'

Bundler.require(*Rails.groups)

require_relative '../lib/middleware/error_report'

module Backend
  class Application < Rails::Application
    config.load_defaults 7.1
    config.autoload_lib(ignore: %w[assets middleware tasks])
    config.api_only = true
    config.middleware.use ErrorReport
    config.hosts << 'www.example.com'
    config.hosts << 'localhost'

    config.generators do |g|
      g.test_framework :rspec,
                       fixtures: false
    end
  end
end
