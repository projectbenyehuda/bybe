# frozen_string_literal: true

module SystemSpecHelpers
  # Resize the browser window. Note that the :narrow_viewport tag only picks the Chrome driver
  # (headless Firefox will not go below 500px wide) -- it does NOT resize anything, and the
  # before hook in spec/support/capybara.rb sizes every `:js, type: :system` spec to 1400x900.
  # A spec asserting mobile layout therefore has to call this itself.
  def resize_window(width, height)
    page.driver.browser.manage.window.resize_to(width, height)
  end

  # Wait until the page (or, if given, a scrollable element node) has scrolled away from the top,
  # and return the resulting offset. Capybara's matchers cannot express a scroll position, so we
  # drive its own polling loop rather than sleeping for an animation to finish.
  def wait_until_scrolled(element = nil, wait: Capybara.default_max_wait_time)
    page.document.synchronize(wait, errors: [Capybara::ExpectationNotMet]) do
      offset = if element
                 element.evaluate_script('this.scrollTop').to_f
               else
                 page.evaluate_script('window.pageYOffset || document.documentElement.scrollTop').to_f
               end
      raise Capybara::ExpectationNotMet, "still scrolled to the top (offset #{offset})" unless offset > 0

      offset
    end
  end

  # Wait until a Bootstrap 4 modal has finished its show transition. Bootstrap adds `.show` at the
  # START of the fade, and silently ignores `modal('hide')` until the transition ends -- so a spec
  # that waits only for `.show` and then quickly submits can leave the modal stuck open.
  def wait_until_modal_shown(selector, wait: Capybara.default_max_wait_time)
    page.document.synchronize(wait, errors: [Capybara::ExpectationNotMet]) do
      transitioning = page.evaluate_script("!!($('#{selector}').data('bs.modal') || {})._isTransitioning")
      raise Capybara::ExpectationNotMet, "modal #{selector} is still transitioning" if transitioning
    end
  end

  # Bottom edge (in viewport px) of the visible site header, i.e. of #header (not the outer
  # <header> element, which may extend above the viewport). The lowest edge is taken in case a page
  # renders more than one #header (the backend's tag moderation header partial does).
  def header_bottom
    page.evaluate_script(<<~JS)
      Math.max.apply(null, Array.from(document.querySelectorAll('[id="header"]'))
        .map(function(el) { return el.getBoundingClientRect().bottom; }))
    JS
  end

  # Top edge (in viewport px) of an element: a Capybara node, or the first match of a CSS selector.
  def viewport_top(target)
    if target.is_a?(String)
      page.evaluate_script('document.querySelector(arguments[0]).getBoundingClientRect().top', target)
    else
      page.evaluate_script('arguments[0].getBoundingClientRect().top', target)
    end
  end

  # Expects the element (a Capybara node or CSS selector) not to be covered by the site header: its
  # top edge is at or below the header's bottom edge (give or take 2px of sub-pixel rounding). With
  # max_gap, also expects it to sit no more than that many px below the header -- i.e. that a scroll
  # actually brought it up to the top.
  def expect_clear_of_header(target, max_gap: nil)
    top = viewport_top(target)
    bottom = header_bottom
    label = target.is_a?(String) ? target : target.tag_name
    expect(top).to be >= bottom - 2, "#{label} (top #{top}) is hidden behind the header (bottom #{bottom})"
    return unless max_gap

    expect(top).to be <= bottom + max_gap,
                   "#{label} (top #{top}) is more than #{max_gap}px below the header (bottom #{bottom})"
  end

  # Scrolls the window to the offset and lets the page settle for a number of animation frames (enough for
  # the layout's scroll handler to toggle the header's .scrolled state and for any resulting layout
  # change to be applied). Returns the final scroll offset and how many times the <header>
  # element's .scrolled class flipped meanwhile -- more than one flip means the header oscillates.
  def scroll_and_settle(offset, frames: 20)
    page.evaluate_async_script(<<~JS, offset, frames)
      var y = arguments[0], frames = arguments[1], done = arguments[arguments.length - 1];
      var header = document.querySelector('header');
      var flips = 0, last = header.classList.contains('scrolled');
      var observer = new MutationObserver(function() {
        var now = header.classList.contains('scrolled');
        if (now !== last) { flips++; last = now; }
      });
      observer.observe(header, { attributes: true, attributeFilter: ['class'] });
      window.scrollTo(0, y);
      (function tick(n) {
        if (n <= 0) {
          observer.disconnect();
          done({ scroll_y: Math.round(window.pageYOffset), flips: flips });
        } else {
          requestAnimationFrame(function() { tick(n - 1); });
        }
      })(frames);
    JS
  end

  # Waits until the window's scroll position has stopped changing (e.g. after a click that starts a
  # smooth or animated scroll) and returns it. Polls in the browser, one animation frame at a time.
  # (Capybara caps async scripts at its default wait time, hence the using_wait_time.)
  def wait_for_scroll_to_settle(stable_frames: 15, timeout_ms: 5000)
    using_wait_time((timeout_ms / 1000.0) + 1) { evaluate_scroll_settle_script(stable_frames, timeout_ms) }
  end

  def evaluate_scroll_settle_script(stable_frames, timeout_ms)
    page.evaluate_async_script(<<~JS, stable_frames, timeout_ms)
      var needed = arguments[0], timeout = arguments[1], done = arguments[arguments.length - 1];
      var start = performance.now(), last = window.pageYOffset, stable = 0;
      (function tick() {
        var now = window.pageYOffset;
        stable = (now === last) ? stable + 1 : 0;
        last = now;
        if (stable >= needed || performance.now() - start > timeout) {
          done(Math.round(now));
        } else {
          requestAnimationFrame(tick);
        }
      })();
    JS
  end

  # Check if WebDriver is available and configured for system specs with JavaScript
  def webdriver_available?
    return false unless defined?(Capybara::Selenium)

    session = nil

    begin
      driver = Capybara.current_driver
      return false if driver.nil?

      # Instantiate a session and perform a simple operation to ensure the driver works
      session = Capybara::Session.new(driver, Capybara.app)
      session.visit('about:blank')

      true
    rescue StandardError => e
      Rails.logger.warn("WebDriver check failed: #{e.class}: #{e.message}")
      false
    ensure
      # Best-effort cleanup so we don't leave stray browser instances running
      begin
        session.driver.quit if session && session.driver.respond_to?(:quit)
      rescue StandardError => cleanup_error
        Rails.logger.debug("WebDriver cleanup failed: #{cleanup_error.class}: #{cleanup_error.message}") if defined?(Rails)
      end
    end
  end
end

RSpec.configure do |config|
  config.include SystemSpecHelpers, type: :system
end
