require 'rails_helper'
require 'net/http'

RSpec.describe 'GooglesController' do
  let(:key) { OpenSSL::PKey::RSA.new(2048) }
  let(:claims) do
    { iss: 'https://accounts.google.com', aud: 'our-client-id', sub: '211179818033166377843', exp: 1.hour.from_now.to_i,
      name: 'testgoogle', email: 'testgoogle@mail.com', email_verified: true }
  end

  before do
    create_list(:music, 3)
    create(:solo_wallpaper)
    create(:multi_wallpaper)
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('GOOGLE_CLIENT_ID', nil).and_return('our-client-id')
    # Googleの公開鍵の代わり
    keys = { keys: [JWT::JWK.new(key, kid: 'google-key').export] }.to_json
    allow(Net::HTTP).to receive(:get_response).and_return(instance_double(Net::HTTPOK, value: nil, body: keys))
  end

  def id_token(changes = {}, signing_key: key, alg: 'RS256', kid: 'google-key')
    JWT.encode(claims.merge(changes).compact, signing_key, alg, { kid: })
  end

  def login(params)
    post '/auth/google/callback', params:, as: :json
  end

  def logged_in_user
    token = response.parsed_body.dig('user', 'token')
    User.find(JWT.decode(token, Rails.application.secret_key_base).first['user_id'])
  end

  describe '#callback' do
    context 'GoogleのIDトークンが正しいとき' do
      it '初めてなら、ユーザーを作ってtokenを返す' do
        expect { login(id_token:) }.to change(User, :count).by(1)
        expect(response).to have_http_status(:ok)
        expect(logged_in_user).to have_attributes(provider: 'google', uid: claims[:sub], name: 'testgoogle', email: 'testgoogle@mail.com')
      end

      it '2回目は、名前やメールアドレスが変わっていても同じユーザーになる' do
        login(id_token:)
        user = logged_in_user
        expect { login(id_token: id_token({ name: 'new name', email: 'new@mail.com' })) }.not_to change(User, :count)
        expect(logged_in_user).to eq(user)
      end

      it 'IDトークンの外で送られた値は使わない' do
        login(id_token: id_token({ sub: '1', email: 'victim@mail.com' }))
        login(id_token:, uid: '1', email: 'victim@mail.com', name: 'x')
        expect(logged_in_user.uid).to eq(claims[:sub])
      end

      it 'パスワードで登録した人のメールアドレスでは、その人としてログインできない' do
        create(:user, email: claims[:email])
        expect { login(id_token:) }.not_to change(User, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).not_to include('token')
      end
    end

    context 'Googleの認証を通っていないとき' do
      before { create(:user, provider: 'google', uid: claims[:sub], name: claims[:name], email: claims[:email]) }

      def expect_refused(params)
        expect { login(params) }.not_to change(User, :count)
        expect(response).to have_http_status(:unauthorized)
        expect(response.body).not_to include('token')
      end

      # 公開されている鍵を、共通鍵の方式（HS256）の鍵として使った偽物。jwtは作らせてくれないので、手で組み立てる。
      def signed_with_the_public_key
        body = [{ alg: 'HS256', kid: 'google-key' }, claims].map { |part| Base64.urlsafe_encode64(part.to_json, padding: false) }.join('.')
        "#{body}.#{Base64.urlsafe_encode64(OpenSSL::HMAC.digest('SHA256', key.public_key.to_pem, body), padding: false)}"
      end

      it 'IDトークンがなければ拒む' do
        expect_refused({})
        expect_refused(email: claims[:email])
        expect_refused(provider: 'google', uid: claims[:sub], name: claims[:name], email: claims[:email])
        expect_refused(id_token: '')
        expect_refused(id_token: 'a.b.c')
        expect_refused(id_token: { a: 1 })
      end

      it '別の鍵や、別の方式で署名されていれば拒む' do
        expect_refused(id_token: id_token({}, signing_key: OpenSSL::PKey::RSA.new(2048)))
        expect_refused(id_token: id_token({}, signing_key: OpenSSL::PKey::RSA.new(2048), kid: 'unknown'))
        expect_refused(id_token: signed_with_the_public_key)
        expect_refused(id_token: id_token({}, signing_key: nil, alg: 'none'))
      end

      it '別のアプリ向け、別の発行元、期限切れなら拒む' do
        expect_refused(id_token: id_token({ aud: 'other-client-id' }))
        expect_refused(id_token: id_token({ aud: nil }))
        expect_refused(id_token: id_token({ iss: 'https://example.com' }))
        expect_refused(id_token: id_token({ exp: 1.minute.ago.to_i }))
        expect_refused(id_token: id_token({ exp: nil }))
      end

      it '誰のものか分からない、またはメールアドレスが未確認なら拒む' do
        expect_refused(id_token: id_token({ sub: nil }))
        expect_refused(id_token: id_token({ sub: '' }))
        expect_refused(id_token: id_token({ email_verified: false }))
      end

      it 'バックエンドにGOOGLE_CLIENT_IDがなければ、すべて拒む' do
        allow(ENV).to receive(:fetch).with('GOOGLE_CLIENT_ID', nil).and_return(nil)
        expect_refused(id_token:)
        expect_refused(id_token: id_token({ aud: nil }))
        allow(ENV).to receive(:fetch).with('GOOGLE_CLIENT_ID', nil).and_return('')
        expect_refused(id_token: id_token({ aud: '' }))
      end
    end

    it 'Googleの公開鍵を取れなければ、ログインさせない' do
      allow(Net::HTTP).to receive(:get_response).and_raise(SocketError)
      login(id_token:)
      expect(response).to have_http_status(:service_unavailable)
      expect(response.body).not_to include('token')
    end
  end
end
