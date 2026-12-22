require 'net/http'

# GoogleのIDトークンを検証する。ログインする人を決めてよいのは、ここを通った値だけ。
# https://developers.google.com/identity/openid-connect/openid-connect#validatinganidtoken
class GoogleIdToken
  class Invalid < StandardError; end
  class KeysUnavailable < StandardError; end

  KEYS_URI = URI('https://www.googleapis.com/oauth2/v3/certs')
  ISSUERS = ['https://accounts.google.com', 'accounts.google.com'].freeze
  CACHE_KEY = 'google_id_token_keys'.freeze
  NETWORK_ERRORS = [SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError, JSON::ParserError].freeze

  # 検証した中身（sub, email, name など）を返す。1つでも確かめられなければ Invalid になる。
  def self.verify!(token)
    client_id = ENV.fetch('GOOGLE_CLIENT_ID', nil)
    raise Invalid, 'GOOGLE_CLIENT_ID is not set' if client_id.blank?
    raise Invalid, 'no ID token' unless token.is_a?(String)

    claims, = JWT.decode(token, nil, true, algorithms: ['RS256'], jwks: method(:keys), required_claims: %w[exp],
                                           iss: ISSUERS, verify_iss: true, aud: client_id, verify_aud: true)
    raise Invalid, 'no sub' if claims['sub'].blank?
    raise Invalid, 'email is not verified' unless claims['email_verified'] == true

    claims
  rescue JWT::DecodeError => e
    raise Invalid, e.message
  end

  # Googleは鍵を入れ替えるので、知らない鍵なら取り直す。でたらめな鍵の名前で何度も取りに行かないよう、間隔を空ける。
  def self.keys(options)
    cached = Rails.cache.read(CACHE_KEY)
    return cached[:keys] if cached && !(options[:kid_not_found] && cached[:at] < 5.minutes.ago)

    response = Net::HTTP.get_response(KEYS_URI)
    response.value # 2xx以外なら例外になる
    keys = JSON.parse(response.body, symbolize_names: true)
    Rails.cache.write(CACHE_KEY, { keys:, at: Time.current }, expires_in: 1.hour)
    keys
  rescue *NETWORK_ERRORS => e
    raise KeysUnavailable, e.message
  end
  private_class_method :keys
end
