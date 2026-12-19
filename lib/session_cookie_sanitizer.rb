# frozen_string_literal: true

# Drops a _session_id cookie whose percent-decoded bytes are not valid UTF-8 before Rack
# parses cookies. The session store matches the id against a UTF-8 regexp and raises
# ArgumentError for such a value; without the cookie the request is treated anonymously.
class SessionCookieSanitizer
  SESSION_KEY = '_session_id'
  SESSION_PAIR = /(?:\A|;\s*)#{Regexp.escape(SESSION_KEY)}=(?:"[^"]*"|[^;]*)/
  private_constant :SESSION_KEY, :SESSION_PAIR

  def initialize(app)
    @app = app
  end

  def call(env)
    drop_malformed_session_cookie(env)
    @app.call(env)
  end

  private

  def drop_malformed_session_cookie(env)
    header = env['HTTP_COOKIE']
    return if header.nil?

    header = header.b
    session_id = Rack::Utils.parse_cookies_header(header)[SESSION_KEY]
    return if session_id.nil? || session_id.valid_encoding?

    sanitized = header.gsub(SESSION_PAIR, '').sub(/\A;\s*/, '').strip
    if sanitized.empty?
      env.delete('HTTP_COOKIE')
    else
      env['HTTP_COOKIE'] = sanitized
    end

    env.delete(Rack::RACK_REQUEST_COOKIE_HASH)
    Sentry.logger.warn(
      'Dropped a _session_id cookie that is not valid UTF-8',
      path: env['PATH_INFO'],
      session_id: session_id
    )
  end
end
