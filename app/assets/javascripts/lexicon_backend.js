//= require jquery3
//= require rails-ujs
//= require autocomplete_init
//= require sortable.min
//= require verification
//= require jquery.caret
//= require jquery.ddslick.min
//= require insert_image
//= require bootstrap-rtl-4.2.1.bundle.min
//= require general_dialog

// jQuery UI opens the autocomplete menu below its field whatever the room there, so a field near
// the bottom of the screen -- as in the workbench modals -- had its suggestions cut off. Open the
// menu above the field instead when it does not fit below. Set on the prototype so it covers every
// autocomplete field, which rails-jquery-autocomplete creates lazily.
$.ui.autocomplete.prototype.options.position.collision = 'flip';
// Size every menu to its field's width. This used to be repeated in each view with an autocomplete
// field, and since it patches the shared prototype, whichever view loaded last decided for all.
$.ui.autocomplete.prototype._resizeMenu = function () {
    this.menu.element.outerWidth(this.element.outerWidth());
};

$(function() {
    $('a[data-toggle="tab"]').on('show.bs.tab', function (e) {
        const tabHeader = $(e.target);
        const tabContentId = tabHeader.data('target');

        if (tabContentId == null) {
            console.warn('bs-target not found for tab header: #' + tabHeader.id);
            return;
        }

        const tabContent = $(tabContentId);
        if (tabContent.data('load-url') != null && !tabContent.data('load-complete')) {
            reloadContent(tabContent);
        }
    });
});

function reloadContent(tabContent) {
    if (!tabContent.length) return;
    const loadUrl = tabContent.data('load-url');
    if (!loadUrl) return;
    tabContent.load(
        loadUrl,
        function( response, status, xhr ) {
            if ( status == 'error' ) {
                let content = '<h2 class="text-danger">Error: ' + xhr.status + " " + xhr.statusText + '</h2>';
                if (xhr.status == '423') {
                  // Message about locked object
                  content += '<h3>' + xhr.responseText + '</h3>';
                }
                tabContent.html(content);
                tabContent.data('load-complete', null);
            } else {
                tabContent.data('load-complete', true);
            }
        }
    );

}

// The attachments panel is the #attachments tab pane on the entry edit page, but the same panel is
// also shown standalone and inside the verification workbench modal, where there is no pane to
// refresh in place -- reload the page in those cases.
function reloadAttachmentsPanel() {
    const pane = $('#attachments');
    if (pane.length) {
        reloadContent(pane);
    } else {
        reloadPage();
    }
}
