// Behaviour of a collection card on the manage collection page and on the author TOC page.
//
// Bound once here, not in the manage partial: that partial is rendered once per collection card, so
// a handler inside it would be bound (and would run) as many times as the page shows a card.
$(function() {
    // A paratext or a placeholder carries the URL of its edit form in data-edit-url, and a double
    // click on it loads that form into #generalDlg.
    $(document).on('dblclick', '.editable', function(e) {
        var editUrl = $(this).attr('data-edit-url');
        // Nothing to edit, or the double click landed on the Remove link of the item.
        if (!editUrl || $(e.target).closest('a').length) {
            return;
        }
        openModal(editUrl);
    });

    // The Edit link next to the collection title reveals the details form of the collection itself,
    // and its Cancel button hides that form again.
    $(document).on('click', '.editcolbutton', function() {
        $(this).parent().parent().parent().find('.editable_edit').show();
    });
    $(document).on('click', '.cancel_editable_edit', function() {
        $(this).parent().parent().hide();
    });
});
