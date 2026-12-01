// Navbars that highlight the section being read (Bootstrap's scrollspy, or a page's own) may be
// taller -- or, on phones, wider -- than the box they scroll in. Whenever the highlight moves, scroll
// that box so the highlighted item is in view.
//
// Only the box is scrolled, never the page the reader is scrolling (which item.scrollIntoView()
// would also do), and only as far as needed.
var NavbarReveal = (function() {
  var MARGIN = 24; // keep this much of the box around the item, so its neighbours show too

  // The item's nearest ancestor that actually scrolls along the axis ('y' or 'x').
  function scrollBox(item, axis) {
    for (var box = item.parentElement; box && box !== document.body; box = box.parentElement) {
      var overflow = window.getComputedStyle(box)[axis === 'y' ? 'overflowY' : 'overflowX'];
      var overflows = axis === 'y' ? box.scrollHeight > box.clientHeight + 1 : box.scrollWidth > box.clientWidth + 1;
      if ((overflow === 'auto' || overflow === 'scroll') && overflows) { return box; }
    }
    return null;
  }

  // The box may extend past the window (e.g. a sticky column before it sticks), so only its part
  // inside the window counts. Works with RTL boxes too: scrollLeft is only ever moved by a delta.
  function reveal(item, axis) {
    var box = scrollBox(item, axis);
    if (!box) { return; }
    var start = axis === 'y' ? 'top' : 'left', end = axis === 'y' ? 'bottom' : 'right';
    var windowEnd = axis === 'y' ? document.documentElement.clientHeight : document.documentElement.clientWidth;
    var boxRect = box.getBoundingClientRect(), itemRect = item.getBoundingClientRect();
    var visibleStart = Math.max(boxRect[start], 0), visibleEnd = Math.min(boxRect[end], windowEnd);
    var prop = axis === 'y' ? 'scrollTop' : 'scrollLeft';
    if (itemRect[start] < visibleStart + MARGIN) {
      box[prop] -= visibleStart + MARGIN - itemRect[start];
    } else if (itemRect[end] > visibleEnd - MARGIN) {
      box[prop] += itemRect[end] - (visibleEnd - MARGIN);
    }
  }

  function revealItem(item) {
    if (!item) { return; }
    reveal(item, 'y');
    reveal(item, 'x');
  }

  // Bootstrap's scrollspy announces each newly highlighted link on the element it watches (the
  // window, when it is set up on <body>), with the link's href as relatedTarget.
  $(window).on('activate.bs.scrollspy', function(e, data) {
    var target = data && data.relatedTarget;
    if (!target) { return; }
    $('a.active').filter(function() {
      return $(this).attr('href') === target || $(this).attr('data-target') === target;
    }).each(function() { revealItem(this); });
  });

  return { revealItem: revealItem };
})();
