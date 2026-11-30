# frozen_string_literal: true

# Capybara 3.40.0's ChromeDriver#reset! clears storage with
#   Storage.clearDataForOrigin(origin: '*')
# Chrome 158 started validating that origin and rejects '*' ("* is not a valid URL").
# Because Capybara.reset_sessions! resets every pooled session after each example,
# once any Chrome (:narrow_viewport) spec has run, every later system spec fails in teardown.
# Replace the wildcard call with a browser-wide cookie clear plus a per-origin
# local-storage clear for the app server. Remove once Capybara ships a fix.
module ChromeResetOriginFix
  private

  def execute_cdp(cmd, params = {})
    return super unless cmd == 'Storage.clearDataForOrigin' && params[:origin] == '*'

    super('Storage.clearCookies')
    origin = Capybara.current_session.server&.base_url
    return unless origin && params[:storageTypes].to_s.include?('local_storage')

    super(cmd, params.merge(origin: origin, storageTypes: 'local_storage'))
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeResetOriginFix)
