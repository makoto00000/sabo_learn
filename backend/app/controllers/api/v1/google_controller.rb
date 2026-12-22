class Api::V1::GoogleController < ApplicationController
  def callback
    claims = GoogleIdToken.verify!(params[:id_token])
    user = User.find_or_initialize_by(provider: 'google', uid: claims['sub'])

    if user.new_record?
      user.update!(name: claims['name'], email: claims['email'])
      default(user)
    end

    render_user_include_token(user, create_token(user.id), :ok)
  rescue GoogleIdToken::Invalid => e
    login_failed(e, :unauthorized)
  rescue GoogleIdToken::KeysUnavailable => e
    login_failed(e, :service_unavailable)
  rescue ActiveRecord::RecordInvalid => e
    login_failed(e, :unprocessable_content)
  end

  private

  def login_failed(error, status)
    logger.warn("Google login failed: #{error.class} #{error.message}")
    render json: { error: 'ログインに失敗しました' }, status:
  end

  def render_user_include_token(user, jwt_token, status_code)
    render json: { user: { name: user.name, email: user.email, birthday: user.birthday, coin: user.coin, token: jwt_token } }, status: status_code
  end
end
