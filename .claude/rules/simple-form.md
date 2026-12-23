# simple_form Forms — Labels from the Model, Hints per Form Variant

## The rule

Text lives in locale files, the view only names attributes.

1. **A label comes from the model.** Write a bare `f.input :attr` and translate the attribute under
   `activerecord.attributes.<model>` in `config/locales/active_record.he.yml` and
   `active_record.en.yml`:

   ```yaml
   he:
     activerecord:
       attributes:
         collection_item:
           alt_title: כותרת
           markdown: טקסט גולמי
   ```

   When one form needs a different title for the attribute than the name given for `active_record`,
   override it in the `simple_form` locale files instead of passing `label:` or adding a flat key to
   `he.yml`/`en.yml`. `simple_form` resolves a title as `simple_form.labels.<model>.<attr>` first,
   then `human_attribute_name`, then the attribute name, so the override sits next to the hints:

   ```yaml
   he:
     simple_form:
       labels:
         collection_item:
           markdown: טקסט הפאראטקסט
   ```

   The model-wide name stays intact for every other form and for anything else that prints the
   attribute.

2. **A note under a field is a hint, not part of the label.** Put it in
   `simple_form.hints.<model>.<attr>` (`simple_form.he.yml` and `simple_form.en.yml`). A hint is
   looked up per model and attribute, so it renders on *every* form that shows the input; when a
   note only fits one variant, gate the option instead of duplicating the input:

   ```haml
   = f.input :alt_title, required: !@collection_item.paratext?, hint: @collection_item.paratext?
   ```

   `hint: false` suppresses the output, `hint: true` keeps the I18n lookup — the wording stays in
   the locale file, the view holds only the condition.

3. **`required:` states the validation, not the validator.** `simple_form` skips a presence
   validator that carries `:if` or `:unless`
   (`SimpleForm::Helpers::Validators#valid_validator?` calls `!conditional_validators?`), and this
   project leaves `required_by_default` off (`config/initializers/simple_form.rb`), so a
   conditionally validated field renders `optional` with no `required` attribute in *every*
   variant. State the marker yourself — `required: !@collection_item.paratext?`, and
   `required: true` for a field that is always mandatory (`markdown`, whose presence validator is
   conditional too).

## Why

- One wording per field: the label is the attribute's name everywhere, and a form that needs
  another title says so in the `labels` namespace rather than in the view or in a flat key.
- A hint is form-scoped by nature; leaving it ungated put «רק אם צריך» next to a required marker on
  the placeholder form (2026-12-24).
- `simple_form` ignores a presence validator that has a condition, so a mandatory field would
  silently look optional; `required:` restates the condition.

## Scope

Apply it to the forms you are writing or changing. The other `simple_form_for` views keep their
current labels and `label:` calls — this is not a migration, and nothing lints it.

## History

Added 2026-12-24 from the collection item edit dialog work (`collection_item_edit_modal` branch):
labels moved to `activerecord.attributes.collection_item`, the old flat `title_only_if_needed` key
became a gated `simple_form` hint, and `required`/`hint` now follow the paratext/placeholder
variant. The `labels:` override is the escape hatch for a form whose title differs from the model's.
