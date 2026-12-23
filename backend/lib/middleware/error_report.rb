# 500になる例外を送る。応答は変えない。
# Rails 7.1のRails.errorには、APIの例外が届かない（先にShowExceptionsが500の応答に変えるため）。
class ErrorReport
  def initialize(app)
    @app = app
  end

  def call(env)
    @app.call(env)
  rescue StandardError => e
    status = ActionDispatch::ExceptionWrapper.status_code_for_exception(e.class.name)
    ErrorEvent.report(e, ActionDispatch::Request.new(env)) if status >= 500
    raise
  end
end
