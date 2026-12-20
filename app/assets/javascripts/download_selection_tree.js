// Section checkboxes in the collection download/print dialogs (shared/_download_selection_tree).
// Checking a section checks all texts nested under it; a section's checkbox reflects its texts:
// checked when all are checked, indeterminate when only some are.
var TEXT_CHECKBOX_SELECTOR = 'input[name="manifestation_ids[]"]';

function syncSectionCheckboxes(container) {
  $(container).find('.section-checkbox').each(function() {
    var texts = $(this).closest('li.selection-section').find(TEXT_CHECKBOX_SELECTOR);
    var checkedCount = texts.filter(':checked').length;
    this.checked = texts.length > 0 && checkedCount === texts.length;
    this.indeterminate = checkedCount > 0 && checkedCount < texts.length;
  });
}

$(function() {
  $(document).on('change', '.mainlist.multiselect .section-checkbox', function() {
    var texts = $(this).closest('li.selection-section').find(TEXT_CHECKBOX_SELECTOR);
    texts.prop('checked', this.checked);
    // Let the dialog's own handlers update the selected count and select-all state
    // (this also re-syncs section checkboxes via the handler below).
    texts.last().trigger('change');
  });

  $(document).on('change', '.mainlist.multiselect ' + TEXT_CHECKBOX_SELECTOR, function() {
    syncSectionCheckboxes($(this).closest('.mainlist.multiselect'));
  });
});
