# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require 'fileutils'
require 'tmpdir'

RSpec.describe 'ingest_lexicon rake task', :silence_stdout do
  before(:all) do
    Rake.application.rake_require 'tasks/ingest_lexicon'
    Rake::Task.define_task(:environment)
  end

  let(:task) { Rake::Task['ingest_lexicon'] }
  let(:fixtures_dir) { Rails.root.join('spec/fixtures/files/lexicon') }
  let(:work_dir) { Dir.mktmpdir }

  before { task.reenable }

  after { FileUtils.remove_entry(work_dir) }

  # Copies the given fixture php filenames into an isolated working directory
  # so the task only processes the files relevant to the example.
  def stage(*filenames)
    filenames.each { |name| FileUtils.cp(fixtures_dir.join(name), File.join(work_dir, name)) }
  end

  def entry_for(fname)
    LexFile.find_by(fname: fname)&.lex_entry
  end

  it 'marks a five-digit filename as a main entry' do
    stage('00020.php')

    task.invoke(work_dir)

    expect(entry_for('00020.php').main).to be true
  end

  it 'marks a non-five-digit numeric filename as a secondary (non-main) entry' do
    stage('02645001.php')

    task.invoke(work_dir)

    expect(entry_for('02645001.php').main).to be false
  end

  it 'refreshes the title of a not-yet-migrated entry whose source file changed' do
    stage('00020.php')
    task.invoke(work_dir)
    entry = entry_for('00020.php')
    original_title = entry.title
    entry.update!(title: 'כותרת ישנה')
    FileUtils.touch(File.join(work_dir, '00020.php'), mtime: 1.hour.from_now.to_time)

    task.reenable
    task.invoke(work_dir)

    expect(entry.reload.title).to eq(original_title)
  end

  describe 'flag_unmigrated_citations' do
    let(:flag_task) { Rake::Task['flag_unmigrated_citations'] }

    before { flag_task.reenable }

    # A person entry that migrated with no citations at all, from the given source file.
    def migrated_person_without_citations(fixture)
      create(:lex_file, :person, status: :ingested, entry_status: :draft, fname: fixture,
                                 full_path: fixtures_dir.join(fixture).to_s)
    end

    it 'flags an entry whose bibliography section produced no citations' do
      lex_file = migrated_person_without_citations('unparsable_citations.php')

      flag_task.invoke

      expect(lex_file.reload.error_message).to eq(Lexicon::FlagUnmigratedCitations::MESSAGE_KEY)
    end

    it 'leaves entries whose bibliography section is genuinely empty alone' do
      lex_file = migrated_person_without_citations('j9u_only.php')

      flag_task.invoke

      expect(lex_file.reload.error_message).to be_nil
    end

    it 'carries on past a file it cannot read' do
      unreadable = migrated_person_without_citations('00020.php')
      flaggable = migrated_person_without_citations('unparsable_citations.php')
      allow(Lexicon::HtmlUtils).to receive(:parse_file).and_call_original
      allow(Lexicon::HtmlUtils).to receive(:parse_file).with(unreadable.full_path).and_raise(Errno::EACCES)

      flag_task.invoke

      expect(flaggable.reload.error_message).to eq(Lexicon::FlagUnmigratedCitations::MESSAGE_KEY)
      expect(unreadable.reload.error_message).to be_nil
    end

    it 'leaves entries that did migrate citations alone' do
      lex_file = migrated_person_without_citations('unparsable_citations.php')
      lex_file.lex_entry.lex_item.citations << build(:lex_citation)

      flag_task.invoke

      expect(lex_file.reload.error_message).to be_nil
    end
  end

  describe 'lookup_lexicon_archive_urls' do
    let(:lookup_task) { Rake::Task['lookup_lexicon_archive_urls'] }
    let(:snapshot) { 'https://web.archive.org/web/20200101000000/https://dead.example.com/a' }

    before do
      lookup_task.reenable
      allow(Lexicon::WaybackLookup).to receive(:call).and_return(snapshot)
    end

    it 'stores a snapshot for a broken link and a broken citation link' do
      link = create(:lex_link, url: 'https://dead.example.com/a', http_status: 404, checked_at: 1.day.ago)
      citation = create(:lex_citation, person: create(:lex_person), link: 'https://dead.example.com/a',
                                       link_http_status: nil, link_checked_at: 1.day.ago)

      expect { lookup_task.invoke }
        .to output(/Looked up 2 broken links; found 2 archived snapshots/).to_stdout
      expect(link.reload.archive_url).to eq(snapshot)
      expect(citation.reload.link_archive_url).to eq(snapshot)
    end

    it 'skips working, unverifiable, unchecked and already-resolved links' do
      create(:lex_link, url: 'https://ok.example.com/', http_status: 200, checked_at: 1.day.ago)
      create(:lex_link, url: 'https://cf.example.com/', http_status: 403, unverifiable: true, checked_at: 1.day.ago)
      create(:lex_link, url: 'https://new.example.com/', http_status: nil, checked_at: nil)
      create(:lex_link, url: 'https://dead.example.com/b', http_status: 404, checked_at: 1.day.ago,
                        archive_url: snapshot)

      expect { lookup_task.invoke }.to output(/Looked up 0 broken links/).to_stdout
      expect(Lexicon::WaybackLookup).not_to have_received(:call)
    end
  end

  describe 'recheck_broken_lexicon_links' do
    let(:recheck_task) { Rake::Task['recheck_broken_lexicon_links'] }
    let(:checker) { instance_double(Lexicon::CheckExternalLinks) }

    before do
      recheck_task.reenable
      allow(Lexicon::CheckExternalLinks).to receive(:new).and_return(checker)
      allow(checker).to receive(:check_url).and_return(link_check_result(200))
    end

    def broken_link(url)
      create(:lex_link, url: url, http_status: 403, checked_at: 1.day.ago)
    end

    def broken_citation_link(url)
      create(:lex_citation, person: create(:lex_person), link: url,
                            link_http_status: 403, link_checked_at: 1.day.ago)
    end

    it 'flags a link whose host now answers with a bot challenge' do
      link = broken_link('https://www.nli.org.il/he/archives/NNL_ALEPH000000001')
      allow(checker).to receive(:check_url).and_return(link_check_result(403, unverifiable: true))

      recheck_task.invoke

      expect(link.reload.unverifiable).to be true
    end

    it 'flags a citation link whose host now answers with a bot challenge' do
      citation = broken_citation_link('https://www.nli.org.il/he/newspapers/example')
      allow(checker).to receive(:check_url).and_return(link_check_result(403, unverifiable: true))

      recheck_task.invoke

      expect(citation.reload.link_unverifiable).to be true
    end

    # Regression: the summary line used to call .count on the two relations after the loops had
    # already moved rows out of their scopes, so it re-queried the mutated rows and reported far
    # fewer records than it had actually rechecked -- here, zero of each.
    it 'reports what it rechecked, not what still matches the scope afterwards' do
      broken_link('https://recovered.example.com/a')
      broken_citation_link('https://recovered.example.com/b')

      expect { recheck_task.invoke }
        .to output(/Rechecked 1 links and 1 citation links; 0 now unverifiable/).to_stdout
    end

    it 'counts records it reclassified, which have also left the scope' do
      broken_link('https://www.nli.org.il/he/archives/a')
      broken_citation_link('https://www.nli.org.il/he/newspapers/b')
      allow(checker).to receive(:check_url).and_return(link_check_result(403, unverifiable: true))

      expect { recheck_task.invoke }
        .to output(/Rechecked 1 links and 1 citation links; 2 now unverifiable/).to_stdout
    end

    it 'skips an unreachable link (nil status) rather than spending a timeout on it' do
      create(:lex_link, url: 'https://dead.example.com/x', http_status: nil, checked_at: 1.day.ago)

      recheck_task.invoke

      expect(checker).not_to have_received(:check_url)
    end

    it 'skips links already flagged unverifiable' do
      create(:lex_link, url: 'https://www.nli.org.il/he/archives/x', http_status: 403,
                        unverifiable: true, checked_at: 1.day.ago)

      recheck_task.invoke

      expect(checker).not_to have_received(:check_url)
    end

    it 'clears the flag on a link that now answers normally' do
      link = broken_link('https://recovered.example.com/a')

      recheck_task.invoke

      expect(link.reload).to have_attributes(http_status: 200, unverifiable: false)
    end
  end

  describe 'fix_lexicon_titles' do
    let(:fix_task) { Rake::Task['fix_lexicon_titles'] }
    let(:source_file) { fixtures_dir.join('00020.php') }
    let(:correct_title) { Lexicon::ExtractTitle.call(source_file) }

    before { fix_task.reenable }

    # Reproduces what libxml2's ISO-8859-1 fallback used to make of UTF-8 Hebrew
    def mangle(str)
      str.b.force_encoding('ISO-8859-1').encode('UTF-8')
    end

    def raw_entry_with_title(title)
      lex_file = create(:lex_file, :person, entry_status: :raw, fname: '00020.php',
                                            full_path: source_file.to_s)
      lex_file.lex_entry.tap { |entry| entry.update!(title: title) }
    end

    it 're-extracts a mangled title from the source file' do
      entry = raw_entry_with_title(mangle(correct_title))

      fix_task.invoke

      expect(entry.reload.title).to eq(correct_title)
    end

    it 'leaves a well-formed title alone even when it differs from the source file' do
      entry = raw_entry_with_title('כותרת שתוקנה ביד')

      fix_task.invoke

      expect(entry.reload.title).to eq('כותרת שתוקנה ביד')
    end
  end

  describe 'fix_lexicon_link_descriptions' do
    let(:decode_task) { Rake::Task['fix_lexicon_link_descriptions'] }

    before { decode_task.reenable }

    def link_described(description)
      create(:lex_link, url: 'http://www.example.com/story', description: description)
    end

    it 'decodes &nbsp; baked in by the old html2txt' do
      link = link_described('סיפור&nbsp;לדוגמה')

      decode_task.invoke

      expect(link.reload.description).to eq("סיפור\u00A0לדוגמה")
    end

    it 'decodes &amp; baked in by the old html2txt' do
      link = link_described('דוב &amp; בניו')

      decode_task.invoke

      expect(link.reload.description).to eq('דוב & בניו')
    end

    # A single gsub pass, rather than decoding &amp; separately, is what keeps this correct: text
    # that legitimately reads '&lt;' was stored as '&amp;lt;' and must not collapse all the way to '<'.
    it 'decodes a double-escaped entity only one level' do
      link = link_described('&amp;lt; is a less-than sign')

      decode_task.invoke

      expect(link.reload.description).to eq('&lt; is a less-than sign')
    end

    it 'leaves a description with a bare ampersand alone' do
      link = link_described('דוב & בניו')

      decode_task.invoke

      expect(link.reload.description).to eq('דוב & בניו')
    end

    it 'leaves an entity-looking string the sanitizer never emits alone' do
      link = link_described('&copy; 2016')

      decode_task.invoke

      expect(link.reload.description).to eq('&copy; 2016')
    end
  end

  describe 'fix_lexicon_duplicate_url_anchors' do
    let(:trim_task) { Rake::Task['fix_lexicon_duplicate_url_anchors'] }
    let(:checker) { instance_double(Lexicon::CheckExternalLinks) }
    let(:archived) { 'https://web.archive.org/web/20200101/http://example.com/page#section' }

    before do
      trim_task.reenable
      allow(Lexicon::CheckExternalLinks).to receive(:new).and_return(checker)
      allow(checker).to receive(:check_url).and_return(link_check_result(200))
    end

    # The rows this task exists for were written before the before_validation hook, so they have to
    # be planted past it -- saving a duplicated anchor through the model now trims it on the way in.
    def stored_link(attributes)
      create(:lex_link).tap { |link| link.update_columns(attributes) }
    end

    def stored_citation(attributes)
      create(:lex_citation, person: create(:lex_person)).tap { |citation| citation.update_columns(attributes) }
    end

    it 'trims a duplicated anchor from a link url' do
      link = stored_link(url: "#{archived}#section", http_status: nil, checked_at: 1.day.ago)

      trim_task.invoke

      expect(link.reload.url).to eq archived
    end

    # Trimming alone would leave the row still displayed as broken: its nil status was recorded
    # against a URL the checker could not even parse.
    it 'rechecks the repaired url and stores the fresh verdict' do
      link = stored_link(url: "#{archived}#section", http_status: nil, checked_at: 1.day.ago)

      trim_task.invoke

      expect(link.reload).to have_attributes(http_status: 200, unverifiable: false)
    end

    it 'trims a duplicated anchor from a citation link and rechecks it' do
      citation = stored_citation(link: "#{archived}#section", link_http_status: nil, link_checked_at: 1.day.ago)

      trim_task.invoke

      expect(citation.reload).to have_attributes(link: archived, link_http_status: 200)
    end

    it 'trims a duplicated anchor from a citation backup_url' do
      citation = stored_citation(backup_url: '/files/lex/7635/doc.pdf#p3#p3')

      trim_task.invoke

      expect(citation.reload.backup_url).to eq '/files/lex/7635/doc.pdf#p3'
    end

    it 'does not spend a check on a local path' do
      stored_link(url: '/files/lex/7635/doc.pdf#p3#p3')

      trim_task.invoke

      expect(checker).not_to have_received(:check_url)
    end

    it 'leaves a url whose two anchors differ alone' do
      link = stored_link(url: 'http://example.com/page#one#two')

      trim_task.invoke

      expect(link.reload.url).to eq 'http://example.com/page#one#two'
    end

    it 'leaves a url with a single anchor alone' do
      link = stored_link(url: 'http://example.com/page#one')

      trim_task.invoke

      expect(link.reload.url).to eq 'http://example.com/page#one'
    end

    it 'reports how many URLs it repaired' do
      stored_link(url: "#{archived}#section")
      stored_citation(backup_url: '/files/lex/7635/doc.pdf#p3#p3')

      expect { trim_task.invoke }.to output(/2 URLs repaired/).to_stdout
    end
  end

  describe 'fix_lexicon_relative_legacy_urls' do
    let(:absolutize_task) { Rake::Task['fix_lexicon_relative_legacy_urls'] }
    let(:checker) { instance_double(Lexicon::CheckExternalLinks) }
    let(:citation) { create(:lex_citation, person: create(:lex_person)) }

    before do
      absolutize_task.reenable
      allow(Lexicon::CheckExternalLinks).to receive(:new).and_return(checker)
      allow(checker).to receive(:check_url).and_return(link_check_result(404))
    end

    it 'points a citation link at the old lexicon site and records the fresh verdict' do
      citation.update_columns(link: '99995-files/99995019/99995019-384-19-21.pdf', link_http_status: nil)

      absolutize_task.invoke

      expect(citation.reload).to have_attributes(
        link: 'https://benyehuda.org/lexicon/99995-files/99995019/99995019-384-19-21.pdf',
        link_http_status: 404
      )
    end

    it 'keeps the anchor of a relative lexicon page link' do
      citation.update_columns(link: '99995020-84.php#no5-6')

      absolutize_task.invoke

      expect(citation.reload.link).to eq 'https://benyehuda.org/lexicon/99995020-84.php#no5-6'
    end

    it 'repairs a lex link url' do
      link = create(:lex_link).tap { |l| l.update_columns(url: '00460_files/yona_wallachs1.pps') }

      absolutize_task.invoke

      expect(link.reload.url).to eq 'https://benyehuda.org/lexicon/00460_files/yona_wallachs1.pps'
    end

    it 'repairs a citation author link, which has no verdict to record' do
      author = create(:lex_citation_author, citation: citation).tap { |a| a.update_columns(link: '98765.php') }

      absolutize_task.invoke

      expect(author.reload.link).to eq 'https://benyehuda.org/lexicon/98765.php'
      expect(checker).not_to have_received(:check_url)
    end

    it 'leaves absolute and site-rooted urls alone' do
      link = create(:lex_link).tap { |l| l.update_columns(url: 'https://example.com/page') }
      citation.update_columns(backup_url: '/files/lex/7635/doc.pdf')

      absolutize_task.invoke

      expect(link.reload.url).to eq 'https://example.com/page'
      expect(citation.reload.backup_url).to eq '/files/lex/7635/doc.pdf'
    end

    it 'reports how many URLs it repaired' do
      citation.update_columns(link: '98765.php')

      expect { absolutize_task.invoke }.to output(/1 URLs repaired/).to_stdout
    end
  end

  describe 'import_lexicon_authority_designations' do
    let(:import_task) { Rake::Task['import_lexicon_authority_designations'] }
    let(:authority) { create(:authority, name: 'אייל אדר', other_designation: '') }
    let!(:linked) { create(:lex_entry, :person, title: 'איל אדר') }
    let!(:unlinked) { create(:lex_entry, :person, title: 'שרה לוי') }

    before do
      import_task.reenable
      # Simulate a link made before names were imported on linking
      linked.lex_item.update_column(:authority_id, authority.id)
    end

    it "merges the linked Authority's names into the entry, leaving unlinked entries alone" do
      expect { import_task.invoke }.to output("1 entries updated\n").to_stdout
      expect(linked.reload.other_designation).to eq 'אייל אדר'
      expect(linked.normalized_other_designation).to eq 'אייל אדר'
      expect(unlinked.reload.other_designation).to be_nil
    end
  end

  describe 'replace_lexicon_legacy_logos' do
    let(:logo_task) { Rake::Task['replace_lexicon_legacy_logos'] }
    let(:old_nli) { '<img src="/lex/nli.png" data-border="0" width="150" height="45" />' }
    let(:new_nli) { '<img src="/lex/nli-logo.png" data-border="0" width="150" height="50" />' }
    let(:old_heksherim) { '<img src="/lex/heksherim-mainlogo-300x139.jpg" data-border="0" width="64" height="30" />' }
    let(:new_heksherim) { '<img src="/lex/heksherim-logo.png" data-border="0" width="64" height="29" />' }
    let!(:person) { create(:lex_person, bio: "<p>ביוגרפיה #{old_heksherim}</p><td>#{old_nli}</td>") }
    let!(:untouched) { create(:lex_person, bio: '<p>אין כאן לוגו</p>') }
    let!(:publication) { create(:lex_publication, description: "תיאור #{old_nli}", toc: "תוכן #{old_nli}") }
    let!(:issue) { create(:lex_issue, lex_publication: publication, toc: "גיליון #{old_nli}") }

    before do
      logo_task.reenable
      person.update_columns(updated_at: 1.year.ago)
    end

    it 'only reports what it would change, without the apply argument' do
      expect { logo_task.invoke }.to output(
        /LexPerson #{person.id} bio.*4 fields would be updated \(dry run/m
      ).to_stdout

      expect(person.reload.bio).to include(old_nli, old_heksherim)
    end

    it 'replaces the logos in bios, publication descriptions and tables of contents with apply' do
      expect { logo_task.invoke('apply') }.to output(/4 fields updated/).to_stdout

      expect(person.reload.bio).to eq "<p>ביוגרפיה #{new_heksherim}</p><td>#{new_nli}</td>"
      expect(publication.reload).to have_attributes(description: "תיאור #{new_nli}", toc: "תוכן #{new_nli}")
      expect(issue.reload.toc).to eq "גיליון #{new_nli}"
      expect(untouched.reload.bio).to eq '<p>אין כאן לוגו</p>'
    end

    it "does not move the entry's last-updated time for this cosmetic change" do
      expect { logo_task.invoke('apply') }.to output.to_stdout

      expect(person.reload.updated_at).to be < 1.month.ago
    end
  end
end
