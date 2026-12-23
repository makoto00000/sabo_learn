require 'net/http'

# エラーの受け取り側（error-receiver）に1件送る。送れなくても、やり直さない。
class SendErrorJob < ApplicationJob
  TIMEOUT = 3

  def perform(event)
    uri = URI(ENV.fetch('ERROR_RECEIVER_URL'))
    headers = { 'Content-Type' => 'application/json', 'Authorization' => "Bearer #{ENV.fetch('ERROR_RECEIVER_KEY')}" }
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https', open_timeout: TIMEOUT, read_timeout: TIMEOUT) do |http|
      http.post(uri.request_uri, event.to_json, headers)
    end
    Rails.logger.warn("エラーを送れなかった: #{response.code}") unless response.is_a?(Net::HTTPSuccess)
  rescue StandardError => e
    Rails.logger.warn("エラーを送れなかった: #{e.class}")
  end
end
