require 'rails_helper'
require 'socket'

RSpec.describe SendErrorJob do
  let(:server) { TCPServer.new('127.0.0.1', 0) }
  let(:url) { "http://127.0.0.1:#{server.addr[1]}/errors" }

  after { server.close unless server.closed? }

  # 1回だけ受け取り、届いた内容を返す
  def receive_one(status)
    thread = Thread.new do
      client = server.accept
      head = +''
      head << client.gets until head.end_with?("\r\n\r\n")
      body = client.read(head[/content-length: (\d+)/i, 1].to_i)
      client.write "HTTP/1.1 #{status}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
      client.close
      [head, body]
    end
    yield
    thread.value
  end

  before { stub_const('ENV', ENV.to_h.merge('ERROR_RECEIVER_URL' => url, 'ERROR_RECEIVER_KEY' => 'key')) }

  it '鍵を付けて、JSONで送る' do
    head, body = receive_one('202 Accepted') { described_class.perform_now({ app: 'backend', line: 4 }) }

    expect(head).to start_with('POST /errors HTTP/1.1').and match(/^authorization: Bearer key\r$/i).and match(%r{^content-type: application/json\r$}i)
    expect(JSON.parse(body)).to eq('app' => 'backend', 'line' => 4)
  end

  it '断られたら、番号だけをログに残す' do
    allow(Rails.logger).to receive(:warn)
    receive_one('400 Bad Request') { described_class.perform_now({ app: 'backend' }) }

    expect(Rails.logger).to have_received(:warn).with('エラーを送れなかった: 400')
  end

  it '相手につながらなくても、例外を出さない' do
    url
    server.close
    allow(Rails.logger).to receive(:warn)

    expect { described_class.perform_now({ app: 'backend' }) }.not_to raise_error
    expect(Rails.logger).to have_received(:warn).with('エラーを送れなかった: Errno::ECONNREFUSED')
  end
end
