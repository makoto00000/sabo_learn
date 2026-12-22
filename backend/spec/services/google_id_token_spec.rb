require 'rails_helper'
require 'net/http'

RSpec.describe GoogleIdToken do
  include ActiveSupport::Testing::TimeHelpers

  let(:old_key) { OpenSSL::PKey::RSA.new(2048) }
  let(:new_key) { OpenSSL::PKey::RSA.new(2048) }

  before do
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('GOOGLE_CLIENT_ID', nil).and_return('our-client-id')
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    google_has('old' => old_key)
  end

  def google_has(keys)
    body = { keys: keys.map { |kid, key| JWT::JWK.new(key, kid:).export } }.to_json
    allow(Net::HTTP).to receive(:get_response).and_return(instance_double(Net::HTTPOK, value: nil, body:))
  end

  def token(key, kid)
    JWT.encode({ iss: 'accounts.google.com', aud: 'our-client-id', sub: '1', email_verified: true, exp: 1.day.from_now.to_i }, key, 'RS256', { kid: })
  end

  it '公開鍵を毎回は取りに行かない' do
    2.times { described_class.verify!(token(old_key, 'old')) }
    expect(Net::HTTP).to have_received(:get_response).once
  end

  it 'Googleが鍵を入れ替えたら取り直す' do
    described_class.verify!(token(old_key, 'old'))
    google_has('new' => new_key)
    travel 6.minutes
    expect(described_class.verify!(token(new_key, 'new'))['sub']).to eq('1')
  end

  it '知らない鍵の名前を続けて送られても、取りに行くのは1回だけ' do
    3.times { |i| expect { described_class.verify!(token(new_key, "x#{i}")) }.to raise_error(described_class::Invalid) }
    expect(Net::HTTP).to have_received(:get_response).once
  end
end
