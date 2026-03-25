# Be sure to restart your server when you modify this file.
#
# Avoid CORS issues when API is called from the frontend app.
# This is production-safe: allowed origins are driven by an env var.
#
# Read more: https://github.com/cyu/rack-cors

allowed_origins = ENV.fetch("CORS_ORIGINS", "")
                    .split(",")
                    .map(&:strip)
                    .reject(&:empty?)

origins_setting = allowed_origins.empty? ? "*" : allowed_origins

Rails.application.config.middleware.insert_before 0, Rack::Cors do
  allow do
    origins origins_setting

    resource "/api/v1/*",
      headers: :any,
      methods: [ :get, :post, :options ],
      expose: [ "Content-Type" ],
      max_age: 600
  end
end
