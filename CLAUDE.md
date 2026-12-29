# Project instructions for AI agents

Detailed rules live in `.claude/rules/` (git workflow, testing, beads, gh api, dev server, etc.).
Read RAILS_GOTCHAS.md when Rails behaves unexpectedly. See README.md for setup.

## Hard rules
- Never commit or push to a branch you didn't create this session. Branch (`fix/…`, `feature/…`)
  from the current branch, and open a PR with `--base <that branch>`. Don't push or open a PR
  until the user has approved the change.
- Don't run the full rspec suite without approval (40+ min). Run targeted specs and say so.
- Never use `gh pr view` / `gh pr edit`; use `gh api`.

## Stack and conventions
- HAML views, RSpec + Capybara tests, Rails I18n for all user-visible text (add both he.yml and en.yml).
- HAML data attributes go in the nested hash — `data: { item_id: 5 }`, not `'data-item-id': 5`
  (see `.claude/rules/haml-data-attributes.md`).
- simple_form labels come from `human_attribute_name` (override per form under `labels:` in
  `simple_form.<lang>.yml`), a per-field note is a `simple_form.hints` entry gated with
  `hint: <condition>`, and a conditional validation is restated with `required:`
  (see `.claude/rules/simple-form.md`).
- Store I18n *keys* (e.g. `manual_entry`) in the DB, not translated text; translate when displaying.
- The site is Hebrew/RTL. The Bootstrap grid is already RTL, so the first column renders on the right.
- CSS changes go in `application.scss` or other scss files. `BY_*.css` files are read-only.

## Before committing
- `bundle exec rubocop <changed .rb>` and `bundle exec haml-lint <changed .haml>`, then fix all issues
  in the files you touched.
- Every fix needs a regression test, and every feature needs tests (system specs with `js: true` for UI).

## Tracking
- Use `bd` (beads) for all task tracking, never markdown TODOs. Close the bead once the PR exists.
- Put AI planning docs in `history/`.
