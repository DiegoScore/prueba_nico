# config/application.rb
require_relative "boot"

require "rails/all"   # <- esto carga TODAS las railties, incluyendo Active Storage

Bundler.require(*Rails.groups)

module TuApp
  class Application < Rails::Application
    config.load_defaults 7.1
  end
end
