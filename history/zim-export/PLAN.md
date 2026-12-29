# by-3s4l: periodic ZIM export of public-domain texts

Status: **approved 2026-12-29**, implemented on `feature/zim-export`. Decisions: hold back texts with doubtful rights; shim with
`zimwriterfs` as fallback; paratexts included (except in collections with omitted texts or non-PD authorities,
pending confirmation); portraits and bios included; published every two months, last two files kept; not on staging.
Mock-ups are screenshots of a throwaway prototype built from the whole dev database.

## Scope, measured on the dev DB

| | |
|---|---|
| Published texts marked public domain | 25,360 (812 MB of markdown) |
| Authorities with a page | 1,201 (157 portraits fetched) |
| Collection pages | 1,747 |
| Volumes: all PD / mixed | 1,643 / 85 |
| Rendering all pages (7 processes) | 25 s |
| ZIM packing with full-text index | 189 s, 316 MB file, 1.3 GB peak memory |

## Reader experience

No JavaScript at all: some ZIM readers restrict it. Expanding lists are native `<details>`.
Search is the reader app's own, over titles and full text, so we build no search box.

| Page | Mock-up | Contents |
|---|---|---|
| Home | `homeopen.png`, `home.png` | Authorities by letter (expandable), by period (expandable), title letters with counts |
| Authority | `author.png`, `mob.png` | Portrait, years, period, blurb, genre counts; works by role, grouped by volume, then unvolumed works by genre |
| Collection | `coll.png` | Edition details and contents. Non-PD items are grey unlinked titles with a "not included" tag |
| Title letter | `letter.png` | All titles for the letter, with two-letter jump links; "other" covers digits and Latin |
| Text | `text.png` | Breadcrumb, credits, edition, chapter list, text, footnotes, previous/next in volume, live URL |

Kept: palette, Alef font (bundled), genre icons, logo, card style.
Dropped: login, download, print, bookmarks, anthologies, tags, recommendations, sharing, proofing,
donations, lexicon content, sort/filter controls, footnote popovers (they duplicate every footnote).

## Architecture

1. `ZimExport::Catalog`: loads metadata once and decides what is included. The only place holding the rights rule.
2. `ZimExport::PageRenderer`: HAML templates plus one small stylesheet. Reuses `MarkdownToHtml` and
   `MakeHeadingIdsUnique`; I18n keys in he.yml and en.yml. Rewrites internal links, and drops dead or `javascript:` ones.
3. `ZimExport::Images`: resolves ActiveStorage references, resizes with vips, stores each blob once.
4. `Zim::Writer`: FFI wrapper over a small C++ shim.
5. `ZimExport::Verify`: fails the build on a non-PD text, a broken local link, or a `zimcheck` error.
6. `ZimExportJob` in `config/recurring.yml`, plus `rake zim:export[path]` for manual runs.
   The previous file stays published unless the new one passes verification.

`GenerateTocTree` is not reused for authority pages: 3,048 PD texts are in no collection, so it would miss them.

## Findings that need a decision

1. **Rights.** 406 texts are marked PD but credit an authority who is not (250 of them an author or translator),
   e.g. 33 by Zalman Shneour (d. 1959) and 18 translated by Shimshon Meltzer (d. 2000).
   Proposal: export a text only if the expression *and every credited authority* are PD, the rule
   `copyright_expiration` already uses, and list the held-back texts for editors. The prototype does not apply this yet.
2. **libzim has no C API**, only C++, so FFI cannot call it directly. Proposal: a shim of roughly 60 lines,
   compiled in the Docker builder stage (Debian trixie ships libzim 9.2). The prototype did this against 8.2.
   Alternative: write files to disk and run the packaged `zimwriterfs`; no C++ to maintain, but less control
   over which pages appear in search.
3. **Paratexts** (forewords, notes stored on collection items) carry no rights data. Proposal: include them in fully PD
   collections, omit them from mixed ones (20 items).
4. **Portraits and blurbs** carry no rights data either. Proposal: include both, crediting Wikipedia (CC BY-SA)
   where the blurb comes from there.
5. **Publishing.** Proposal: monthly, to S3 through ActiveStorage, at a stable URL, keeping the last two files.
   Submitting to the Kiwix catalogue can follow separately.

## Packing result (prototype, FFI shim, libzim 8.2)

- 28,496 entries, 316 MB, 189 s on the dev machine with 6 workers. Text images are not included.
- `zimcheck` passes structure and metadata, but reports broken links from legacy source content (39 found
  by our own check). The link cleanup in step 2 must remove these before verification can pass.
- Hebrew full-text search works and ignores nikkud. There is no Hebrew stemming, so inflected forms and
  spelling variants do not match each other.
- Peak memory of 1.3 GB needs checking against the production job container.

## Unknown

- Image weight. PD texts reference 4,134 images, but only 2 of those records exist in the dev DB. Needs a production count.
- libzim 9.2 behaviour, and packing time on the production host.
- Very long texts stay on one page, as on the live site: 94 have over 1 MB of markdown (largest 4.2 MB). Needs a check on a phone.

## Proposed sub-beads (created after approval)

1. C++ shim, FFI wrapper, Docker and CI packages
2. Catalog and rights rule, held-back report
3. Text and collection pages
4. Authority, home and letter pages
5. Images and portraits
6. Verification, rake task
7. Recurring job, publishing, download link on the site

1 and 2 are independent. 3 to 5 need 2; 6 needs 1 and 3 to 5; 7 needs 6.
