// Opening the edit dialog of a collection item: a paratext or a placeholder carries the URL of its
// edit form in data-edit-url, and a double click on it loads that form into #generalDlg.
//
// Bound once here, not in the manage partial: that partial is rendered once per collection card, so
// a handler inside it would be bound (and would run) as many times as the page shows a card.
$(function() {
    $(document).on('dblclick', '.editable', function(e) {
        var editUrl = $(this).attr('data-edit-url');
        // Nothing to edit, or the double click landed on the Remove link of the item.
        if (!editUrl || $(e.target).closest('a').length) {
            return;
        }
        openModal(editUrl);
    });
});
