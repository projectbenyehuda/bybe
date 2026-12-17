# data-* Attributes in HAML — Use the Nested `data:` Hash

## The rule

Write data attributes in HAML as a nested hash with underscore keys, never as
quoted `'data-...'` keys sitting next to the other attributes:

```haml
-# good
%button{ type: 'button', data: { dismiss: 'modal', item_id: ci.id } }

-# multi-line, when the tag already has several attributes
.collection_draggable_item{ id: "#{nonce}_collitem_#{ci.id}",
                            data: { focus_on_me: should_focus_on_fresh_item,
                                    ci_id: ci.id } }

-# bad
%button{ type: 'button', 'data-dismiss': 'modal', 'data-item-id': ci.id }
```

Rails converts each underscore in the nested keys to a dash, so
`data: { item_id: 5 }` renders `data-item-id="5"` — markup is unchanged.

## Why

- One convention instead of two keeps the attribute hash scannable: everything
  inside `data: { … }` is a data attribute, no per-key quoting to parse.
- Quotes are only needed for keys that are not valid Ruby symbols; the nested
  form removes that special case.

## Scope

Apply it to the lines you are already editing. Legacy `'data-...'` keys in files
you are not otherwise touching stay as they are — this is not a mass migration,
and no linter enforces it (haml-lint has no such cop).

## History

Added 2026-12-23 during the collection item edit dialog work
(`collection_item_edit_modal` branch), where the same partial mixed
`'data-focus-on-me'` with `data: { confirm: … }`.
