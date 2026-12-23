# 例外から、外に送ってよい欄だけを取り出す。
# 例外の文章（message）には利用者のデータが混ざるので、どの欄にも使わない。
class ErrorEvent
  # どの例外もlib/middlewareを通るので、そこは起きた場所とみなさない
  APP_FILE = %r{\A(?:app|lib)/(?!middleware/)}

  def self.report(error, request)
    return if ENV['ERROR_RECEIVER_URL'].blank?

    event = new(error, request).to_h
    SendErrorJob.perform_later(event) if event
  rescue StandardError => e
    Rails.logger.warn("エラーを送れなかった: #{e.class}")
  end

  def initialize(error, request)
    @error = error
    @request = request
  end

  # アプリのコードを通っていなければ、直す場所が分からないのでnil
  def to_h
    file, location = app_frame
    return unless location

    { app: 'backend', error_class: @error.class.name, file:, line: location.lineno, method: location.base_label,
      route:, detail:, commit: ENV['COMMIT_SHA'].presence }
  end

  private

  def app_frame
    @error.backtrace_locations&.each do |location|
      file = location.absolute_path.to_s.delete_prefix(Rails.root.to_s).delete_prefix('/')
      return [file, location] if file.match?(APP_FILE)
    end
    nil
  end

  def route
    pattern = @request.route_uri_pattern
    "#{@request.request_method} #{pattern.delete_suffix('(.:format)')}" if pattern
  end

  # NoMethodErrorとNameErrorだけは、呼んだ名前と相手の型が分かる
  def detail
    return unless @error.is_a?(NameError) && @error.name

    receiver = receiver_name(@error.receiver)
    kind = @error.is_a?(NoMethodError) ? 'method' : 'name'
    "undefined #{kind} #{@error.name} for #{receiver}" if receiver
  rescue ArgumentError # receiverが記録されていない
    nil
  end

  def receiver_name(receiver)
    case receiver
    when nil then 'nil'
    when Module then receiver.name && "class #{receiver.name}"
    else receiver.class.name
    end
  end
end
