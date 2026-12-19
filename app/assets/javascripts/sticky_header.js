// The site header: a <header> element holding #header, at the top of the page in normal flow and
// kept on screen with position: sticky, so the page content starts below it -- no spacer needed.
//
// Once the page is scrolled past SCROLLED_AT px the header switches to its compact form (the
// .scrolled class on <header> and <body>, styled by the BY_* stylesheets), and back to its tall
// form at UNSCROLLED_AT px or less.
//
// Switching forms must not change the page's layout. If the header's box shrank, the content below
// it would jump up by the difference, and the browser's scroll anchoring would then pull the scroll
// position back below UNSCROLLED_AT -- flipping the header back to tall, and so on, endlessly. So
// while compact, the <header> box keeps its tall height (--header-footprint) with the compact
// #header at its bottom, and sticks at a negative top (--header-stuck-top) that leaves only the
// compact #header on screen. See .scrolled in application.scss.
//
// For whatever else has to clear the header, <html> gets:
//   --header-height     the visible header's current height (for elements stuck below it), and
//   scroll-padding-top  its compact height plus a small gap, since nearly every in-page jump lands
//                       with the header compact: #anchor links, scrollIntoView() and focus changes
//                       then all stop clear of the header, with no offset computed by hand.
var SiteHeader = (function() {
  var SCROLLED_AT = 100;
  var UNSCROLLED_AT = 70;
  // Space left between the header and an element scrolled into view below it.
  var SCROLL_GAP = 10;
  // How far further down a section's top may still be when scrollspy counts it as the one being
  // read, so the section an in-page jump just landed on (SCROLL_GAP below the header) is highlighted.
  var SCROLLSPY_SLACK = 10;

  var header, inner, root;
  var compactHeight = 0;

  function px(value) { return value + 'px'; }

  // Fractional, unlike offsetHeight: a box height rounded off by a fraction of a pixel would still
  // move the content when the header switches forms.
  function height(element) { return element.getBoundingClientRect().height; }

  // The .scrolled rules match through either element, so both must carry the class.
  function applyClass(scrolled) {
    header.classList.toggle('scrolled', scrolled);
    document.body.classList.toggle('scrolled', scrolled);
  }

  // Measures the header in both forms (switching back and forth within this one task, so nothing
  // is painted in between) and publishes the results.
  function measure() {
    var scrolled = header.classList.contains('scrolled');
    applyClass(false);
    var tallHeight = height(header);
    applyClass(true);
    compactHeight = height(inner);
    applyClass(scrolled);

    header.style.setProperty('--header-footprint', px(tallHeight));
    header.style.setProperty('--header-stuck-top', px(compactHeight - tallHeight));
    root.style.setProperty('--header-height', px(scrolled ? compactHeight : tallHeight));
    root.style.scrollPaddingTop = px(scrollPadding());
  }

  function scrollPadding() { return compactHeight + SCROLL_GAP; }

  function setScrolled(scrolled) {
    if (header.classList.contains('scrolled') === scrolled) { return; }
    applyClass(scrolled);
    measure();
  }

  function onScroll() {
    var y = window.pageYOffset;
    if (y >= SCROLLED_AT) {
      setScrolled(true);
    } else if (y <= UNSCROLLED_AT) {
      setScrolled(false);
    }
  }

  $(function() {
    header = document.querySelector('body > header');
    inner = header && header.querySelector('#header');
    if (!inner) { return; } // no site header (print and reading-mode pages, the lexicon backend)

    root = document.documentElement;
    measure();
    onScroll(); // the page may open already scrolled (back navigation, a #hash URL)
    $(window).on('scroll', onScroll);
    // The header changes size on its own too: web fonts loading, a dismissed site notice, a
    // resized window, rows of a page's header partial appearing or wrapping.
    if (window.ResizeObserver) {
      new ResizeObserver(measure).observe(inner);
    } else {
      $(window).on('resize', measure);
    }
  });

  return {
    // Distance from the top of the window at which an in-page jump leaves its target.
    scrollPadding: scrollPadding,

    // The offset at which Bootstrap's scrollspy should consider a section current: a little below
    // where an in-page jump leaves it.
    scrollspyOffset: function() { return scrollPadding() + SCROLLSPY_SLACK; },

    // Scrolls the page so that the element (a DOM node or a jQuery object) lands just below the
    // header -- use this rather than computing an offset from the header's height. Options:
    //   smooth: false  jump instantly instead of animating
    //   block: 'center'  center the element in the window instead
    scrollToElement: function(element, options) {
      var node = element && element.jquery ? element[0] : element;
      if (!node) { return; }
      options = options || {};
      node.scrollIntoView({ block: options.block || 'start', behavior: options.smooth === false ? 'auto' : 'smooth' });
    }
  };
})();
