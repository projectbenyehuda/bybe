# frozen_string_literal: true

require Rails.root.join('lib/session_cookie_sanitizer')

Rails.application.config.middleware.insert_before ActionDispatch::Cookies, SessionCookieSanitizer