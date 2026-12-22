class Api::V1::GoogleController < ApplicationController
  def callback
    @user = User.find_or_initialize_by(user_params)

    default(@user) if @user.new_record? && @user.save!

    if @user
      token = create_token(@user.id)
      render_user_include_token(@user, token, :ok)
    else
      render json: { error: 'ログインに失敗しました' }, status: :unprocessable_content
    end
  rescue StandardError => e
    render json: { error: e.message }, status: :internal_server_error
  end

  private

  def user_params
    params.permit(:provider, :uid, :name, :email)
  end

  def render_user_include_token(user, jwt_token, status_code)
    render json: { user: { name: user.name, email: user.email, birthday: user.birthday, coin: user.coin, token: jwt_token } }, status: status_code
  end
end
