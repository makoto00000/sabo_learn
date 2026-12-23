require 'rails_helper'

RSpec.describe 'エラーの送信' do
  include ActiveJob::TestHelper

  let(:sent) { enqueued_jobs.select { |job| job['job_class'] == 'SendErrorJob' }.map { |job| job['arguments'].first.except('_aj_symbol_keys') } }

  around do |example|
    original = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    # test環境は、500になる例外をそのまま外に投げる。本番と同じく500を返させる
    Rails.application.env_config['action_dispatch.show_exceptions'] = :all
    example.run
  ensure
    Rails.application.env_config['action_dispatch.show_exceptions'] = :rescuable
    ActiveJob::Base.queue_adapter = original
  end

  before do
    stub_const('ENV', ENV.to_h.merge('ERROR_RECEIVER_URL' => 'http://localhost:8787/errors', 'ERROR_RECEIVER_KEY' => 'key', 'COMMIT_SHA' => 'a' * 40))
    create(:new_music)
  end

  def break_music(&)
    allow_any_instance_of(Music).to receive(:ref, &) # rubocop:disable RSpec/AnyInstance
  end

  it '500になるエラーを、決まった欄だけにして送る' do
    break_music { nil.title }
    get '/api/v1/musics?email=taro@example.com'

    expect(response).to have_http_status(:internal_server_error)
    expect(sent).to contain_exactly(
      'app' => 'backend', 'error_class' => 'NoMethodError', 'file' => 'app/models/music.rb', 'line' => 9,
      'method' => 'serializable_hash', 'route' => 'GET /api/v1/musics', 'detail' => 'undefined method title for nil', 'commit' => 'a' * 40
    )
  end

  it '例外の文章や、対象のデータの中身を送らない' do
    user = build(:user, email: 'taro@example.com')
    break_music { user.no_such_method }
    get '/api/v1/musics'
    break_music { raise ArgumentError, 'taro@example.com' }
    get '/api/v1/musics'
    break_music { User.no_such_method }
    get '/api/v1/musics'
    break_music { Class.new.new.no_such_method }
    get '/api/v1/musics'

    expect(sent.pluck('detail')).to eq ['undefined method no_such_method for User', nil, 'undefined method no_such_method for class User', nil]
    expect(sent.to_json).not_to include('taro')
  end

  it 'URLに入っている値ではなく、経路の形を送る' do
    allow(JWT).to receive(:decode).and_raise(ArgumentError)
    post '/api/v1/user/music/98765', headers: { Authorization: 'Bearer token' }

    expect(sent.pluck('route', 'method')).to eq [['POST /api/v1/user/music/:id', 'authenticate']]
    expect(sent.to_json).not_to include('98765')
  end

  it 'アプリのコードを通っていないエラーは、場所が分からないので送らない' do
    allow_any_instance_of(Api::V1::UsersController).to receive(:authenticate).and_raise(ArgumentError) # rubocop:disable RSpec/AnyInstance
    get '/api/v1/user'

    expect(response).to have_http_status(:internal_server_error)
    expect(sent).to be_empty
  end

  it '404になる例外は送らない' do
    break_music { raise ActiveRecord::RecordNotFound }
    get '/api/v1/musics'

    expect(response).to have_http_status(:not_found)
    expect(sent).to be_empty
  end

  it '送り先が決まっていなければ送らない' do
    stub_const('ENV', ENV.to_h.except('ERROR_RECEIVER_URL'))
    break_music { raise ArgumentError }
    get '/api/v1/musics'

    expect(response).to have_http_status(:internal_server_error)
    expect(sent).to be_empty
  end

  it '送る処理が失敗しても、応答は変わらない' do
    allow(SendErrorJob).to receive(:perform_later).and_raise('queue is down')
    break_music { raise ArgumentError }
    get '/api/v1/musics'

    expect(response).to have_http_status(:internal_server_error)
  end
end
