require 'rails_helper'
require 'net/http'

# 移行のためのテスト。contract/requests.jsonの操作をして、応答とDBに残った値を、contract/expected.jsonと比べる。
# 新しいAPI（api/）も同じファイルでテストするので、両方が通れば動きは同じ。
# 操作を足したら `RECORD=1 bundle exec rspec spec/requests/contract_spec.rb` で、このRailsの動きを記録し直す。
RSpec.describe 'Contract' do
  dir = Rails.root.join(ENV.fetch('CONTRACT_DIR', '../contract'))
  contract = JSON.parse(dir.join('requests.json').read)
  expected_file = dir.join('expected.json')
  recorded = {}

  # 新しいAPIに移さない列
  not_compared = %w[passwordDigest password_digest]
  dumped = {
    'users' => %w[id name email birthday coin provider uid solo_wallpaper_id multi_wallpaper_id is_new_user],
    'wallpaper_purchases' => %w[user_id wallpaper_id], 'music_purchases' => %w[user_id music_id],
    'playlists' => %w[id user_id name music_order], 'playlist_musics' => %w[playlist_id music_id]
  }

  let(:key) { OpenSSL::PKey::RSA.new(2048) }

  before do
    now = Time.current
    contract['tables'].each { |table, rows| insert(table, rows.map { |row| row.merge('created_at' => now, 'updated_at' => now) }) }
    # エラーの応答を、本番と同じにする
    allow(Rails.application).to(receive(:env_config).and_wrap_original { |m| m.call.merge('action_dispatch.show_detailed_exceptions' => false) })
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('GOOGLE_CLIENT_ID', nil).and_return('our-client-id')
    keys = { keys: [JWT::JWK.new(key, kid: 'google-key').export] }.to_json
    allow(Net::HTTP).to receive(:get_response).and_return(instance_double(Net::HTTPOK, value: nil, body: keys))
  end

  after(:all) { expected_file.write("#{JSON.pretty_generate(recorded)}\n") if ENV['RECORD'] } # rubocop:disable RSpec/BeforeAfterAll

  def insert(table, rows) = table.classify.constantize.insert_all!(rows) # rubocop:disable Rails/SkipsModelValidations

  def id_token(claims)
    all = { iss: 'https://accounts.google.com', aud: 'our-client-id', exp: 1.hour.from_now.to_i, email_verified: true }.merge(claims.symbolize_keys)
    JWT.encode(all, key, 'RS256', { kid: 'google-key' })
  end

  def send_request(request)
    return post('/auth/google/callback', params: { id_token: id_token(request['google']) }, as: :json) if request['google']

    authorization = request['as'] ? "Bearer #{ApplicationController.new.create_token(request['as'])}" : request['authorization']
    public_send(request['method'].downcase, request['path'], params: request['body'], as: :json, headers: { Authorization: authorization }.compact)
  end

  # 毎回変わる値を、形を表す言葉に替える
  def normalize(value, not_compared)
    case value
    when Hash
      value.except(*not_compared).to_h { |k, v| [k, k == 'token' ? '<token>' : normalize(v, not_compared)] }
    when Array then value.map { |v| normalize(v, not_compared) }
    when /\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z\z/ then '<time>'
    else value
    end
  end

  def rows(dumped) = dumped.to_h { |table, columns| [table, table.classify.constantize.order(:id).map { |row| row.as_json.slice(*columns) }] }

  # 操作の前後で変わった行。値が変わった行は、addedとremovedの両方に出る。
  def changes(before, after)
    { 'added' => [after, before], 'removed' => [before, after] }.transform_values do |(some, others)|
      some.to_h { |table, rows| [table, (rows - others[table]).map { |row| hide_new_ids(row, table, before) }] }.compact_blank
    end
  end

  def hide_new_ids(row, table, before)
    { 'users' => 'user_id', 'playlists' => 'playlist_id' }.to_h { |of, key| [of, table == of ? 'id' : key] }.each do |of, column|
      row[column] = "<new #{of.singularize}>" if row[column] && before[of].pluck('id').exclude?(row[column])
    end
    row
  end

  contract['requests'].each do |request|
    it request['name'] do
      before = rows(dumped)
      send_request(request)
      result = { 'status' => response.status, 'body' => normalize(response.parsed_body, not_compared), **changes(before, rows(dumped)) }
      recorded[request['name']] = result
      expect(result).to eq(JSON.parse(expected_file.read)[request['name']]) unless ENV['RECORD']
    end
  end

  it '記録した操作に、余りや漏れがない' do
    expect(JSON.parse(expected_file.read).keys).to eq(contract['requests'].pluck('name')) unless ENV['RECORD']
  end
end
