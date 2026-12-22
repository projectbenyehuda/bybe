# frozen_string_literal: true

module Lexicon
  # This service accepts HTML content reprsenting citations list for a Lexicon Entry and parses it using OpenAI API
  class ParseCitations < ApplicationService
    include TextLinkExtraction

    # Class describing schema for JSON we expect to receive from LLM in response
    class CitationsSchema < Schematist::Schema
      description 'Bibliography records parsed from an HTML citations list, grouped by subject.'

      array :result, description: 'One entry per subject heading of the source list' do
        object do
          any_of :subject do
            description 'Name of the work the records are about, without the heading wording; null for ' \
                        'a list without a header.'
            string
            null
          end

          array :works, description: 'Works of this subject, in source order' do
            object do
              array :authors, description: 'Authors of the work in source order; empty when it names none' do
                object do
                  string :name, description: 'Author name as written in the source'
                  any_of :link do
                    description 'Link to the page about this author; null when the name is not a link.'
                    string
                    null
                  end
                end
              end

              any_of :title do
                description 'Title of the work (e.g. of the article), without surrounding quotes; null when ' \
                            'the record names no title.'
                string
                null
              end

              any_of :from_publication do
                description 'Publication the work appeared in (collection, journal), with the year, issue ' \
                            'number or volume that identify it; null when the record names none.'
                string
                null
              end

              any_of :pages do
                description 'Page or page interval as written, e.g. "7" or "5-12"; null when absent.'
                string
                null
              end

              any_of :link do
                description 'URL of the work itself, taken from an inline link naming the work; never a link ' \
                            'on the publication, never the data-file-link attribute value; null when absent.'
                string
                null
              end

              any_of :backup_url do
                description 'Value of the <li> data-file-link attribute; null when the element has none.'
                string
                null
              end

              any_of :notes do
                description 'Additional notes not fitting other fields, e.g. "First published at..."; null ' \
                            'when absent.'
                string
                null
              end
            end
          end
        end
      end
    end

    SYSTEM_PROMPT = <<PROMPT
  User will send you a set of bibliography records in html form, most of them in Hebrew, but English and other
  languages are possible. Each record represents single work (e.g. book, or article) about a person, or one of this
  person's works.

  Usually bibliography is represented as a set of <ul> tags, with optional short header before each. Header represents
  subject, and <li> elements inside <ul> represent individual works about this subject. Subject contains only the name
  of the subject work: for a header "about `My Life`" it is "My Life", and a list without a header gives null.

  Turn every <li> into one work. If the whole title is in quotes, remove the quotes. An author name may carry the
  period that ends the record ("וויינר, חיים."); that period is not part of the name, so drop it, but keep the
  periods that belong to an initial ("פנואלי, ש.י."). Include in `from_publication` the details that identify the
  publication: the year, the issue number for a journal article, the volume for a multivolume collection, etc.

  A link on the name of the book, collection or journal reported in `from_publication` is NOT the work's link: when it
  is the only inline link in the record, `link` must be null. Such links are recovered separately, so nothing is lost
  by leaving them out. Do NOT use a `data-file-link` attribute value for `link` either: it belongs in `backup_url`.
PROMPT

    # Above this many <li> a whole bibliography no longer fits in one model response: the model
    # emits every subject header but only the first work or two of the later groups, silently
    # losing most of the citations (00540.php: 202 items in, ~66 out). Beyond the threshold the
    # section is split at its subject headings and one request is issued per heading.
    MAX_SINGLE_REQUEST_CITATIONS = 120

    def call(html)
      Rails.logger.info('Parsing citations HTML with LLM API started.')
      @source_items = []
      # Preprocessing, and the two recovery passes below, deliberately run over the whole section
      # rather than per batch: @source_items must stay complete, and the "assign each citation at
      # most once" bookkeeping must see every citation, for aggregation to be safe.
      html = preprocess_source_items(html)
      batches = split_into_batches(html)
      Rails.logger.info("Parsing citations in #{batches.size} request(s).")
      result = batches.flat_map { |batch| parse_batch(batch) }

      # The LLM is unreliable at copying data-file-link into backup_url, so we
      # recover it deterministically from the asterisk links we captured.
      recover_backup_urls(result)
      # The LLM only reports one link per citation, so inline links sitting in other parts of the
      # record (typically the publication the citation appeared in) are recovered separately.
      assign_text_links(result)

      Rails.logger.info('Parsing citations complete.')
      result
    end

    # A bracketed descriptor standing where a title belongs, e.g. "[ביקורת]" (review) or
    # "[מחבר לא מזוהה]" (unidentified author). Kept with its brackets, matching how the same
    # placeholder is already stored when the <li> does have an author to precede it.
    PLACEHOLDER_TITLE = /\A\[.+\]\.?\z/m

    private

    # Parses one request's worth of HTML into LexCitations. A batch that comes back unparseable
    # raises, aborting the entry exactly as a bad single request does today — a silently partial
    # bibliography is the bug being fixed here.
    def parse_batch(html)
      chat = RubyLLM.chat(model: 'gpt-6-luna')
      chat.with_instructions(SYSTEM_PROMPT)
          .with_schema(CitationsSchema)
          .with_thinking(effort: :low)

      response = chat.ask(html.squish)
      result = []

      json_response = JSON.parse(response.content)
      json_response['result'].each do |subject_works|
        subject = subject_works['subject']
        subject_works['works'].each.with_index do |work, index|
          title = sanitize_smart_quotes(work['title'])
          authors = work['authors'] || []

          # A legacy <li> whose only bold content is a bracketed placeholder standing in for a
          # missing title (e.g. "<b>[ביקורת].</b> <u>ספרות ילדים ונוער</u>, ...") has nothing at
          # all in its author slot, so the LLM reads the placeholder as the author and returns a
          # null title. Promote it back to the title rather than discarding a record that still
          # carries its subject, publication and pages.
          if title.blank? && placeholder_author?(authors)
            title = sanitize_smart_quotes(authors.first['name'])
            authors = []
          end

          if title.blank?
            Rails.logger.warn("ParseCitations: skipping citation with blank title (subject=#{subject.inspect})")
            next
          end

          citation = LexCitation.new(
            subject: sanitize_smart_quotes(subject),
            title: title,
            from_publication: sanitize_smart_quotes(work['from_publication']),
            pages: sanitize_smart_quotes(work['pages']),
            link: work['link'],
            backup_url: work['backup_url'],
            notes: sanitize_smart_quotes(work['notes']),
            seqno: index + 1
          )

          authors.each do |author|
            author = citation.authors.build(name: author['name'], link: author['link'])
            update_link(author)
          end
          dedupe_author_entries(citation)

          result << citation
        end
      end

      result
    end

    # Splits the section into the HTML of one request per subject heading, or returns it whole
    # when a single request can be trusted with it.
    def split_into_batches(html)
      doc = Nokogiri::HTML::DocumentFragment.parse(html)
      total = doc.css('li').size
      return [html] if total <= MAX_SINGLE_REQUEST_CITATIONS

      batches = subject_batches(doc)
      # Batching must never lose a citation the single request would have kept: a bare <li>
      # outside any <ul> belongs to no batch, and ExtractCitations does admit such markup.
      return [html] unless batches.any? && batches.sum { |batch| batch[:count] } == total

      batches.pluck(:html)
    end

    # One batch per non-empty top-level list, its heading nodes prepended. Lists nested inside an
    # <li> are left out: they are sub-citations of the work that contains them and must travel
    # with it (see the 00156.php regression).
    def subject_batches(doc)
      lists = doc.css('ul').reject { |list| list.ancestors('li').any? }
      lists.filter_map do |list|
        count = list.css('li').size
        next if count.zero?

        { html: (heading_nodes_for(list, lists) << list).map(&:to_html).join("\n"), count: count }
      end
    end

    # The subject of a list is written in the nodes just before it (typically a <font>), so those
    # travel with it. Walks back to the previous top-level list — including the empty <ul></ul>
    # separators legacy pages put between sections, which is precisely why empty lists are kept in
    # `lists` — skipping blank filler such as <hr> and <font></font> on the way.
    def heading_nodes_for(list, lists)
      nodes = []
      node = list.previous_element
      while node.present? && lists.exclude?(node)
        nodes.unshift(node) if node.text.present?
        node = node.previous_element
      end
      nodes
    end

    # True when the work's single author is a bracketed placeholder rather than a real name.
    # Only consulted once the title is known to be blank, so a bracketed author accompanying a
    # genuine title (e.g. "[יעוז, חנה]. שיחה עם...") is never disturbed. An author carrying a
    # link is a real entry reference and is left alone, since promoting it would lose the link.
    def placeholder_author?(authors)
      return false unless authors.size == 1

      authors.first['link'].blank? && authors.first['name'].to_s.strip.match?(PLACEHOLDER_TITLE)
    end

    def update_link(author)
      return if author.link.blank?

      match = author.link.match(%r{/lex/entries/(?<entry_id>\d+)})
      if match.present?
        entry_id = match[:entry_id]
        entry = LexEntry.find_by(id: entry_id)
        if entry.present? && entry.entry_type == :person
          # name used for Author can be different from entry title (e.g. alias)
          author.name = nil if author.name == entry.title
          author.link = nil
          author.entry = entry
        end
      end
    end

    # A citation may name the same lexicon entry for more than one author: the legacy markup
    # links two people to one entry (00457.php links both names of "יעוז-קסט. חנה ואיתמר." to
    # Itamar's), or the LLM reads a linked book title as a second author. LexCitationAuthor allows
    # an entry only once per citation, and since that is checked only on insert, the duplicate
    # failed the whole entry's ingestion (#1849). The first author keeps the entry; a later one
    # becomes a plain-text author under its own name, so no name is lost and an editor can fix the
    # link. A later one with no name of its own (it matched the entry title) is simply a repeat.
    def dedupe_author_entries(citation)
      seen_entry_ids = Set.new
      citation.authors.to_a.each do |author|
        next if author.entry.nil? || seen_entry_ids.add?(author.entry.id)

        if author.name.blank?
          citation.authors.delete(author)
        else
          author.entry = nil
        end
      end
    end

    def sanitize_smart_quotes(text)
      text&.gsub(/[\u201C\u201D\u05F4]/, 34.chr)&.gsub(/[\u2018\u2019]/, 39.chr)
    end

    # Records every citation <li> of the source -- its text, its inline anchors, and the backup
    # file its asterisk link points at -- so that data the LLM drops or misfiles can be recovered
    # deterministically and joined back to the parsed citation. Asterisk anchors are moved into a
    # data-file-link attribute and removed, since the LLM otherwise mistakes them for the
    # citation's own link.
    def preprocess_source_items(html)
      doc = Nokogiri::HTML::DocumentFragment.parse(html)
      modified = false
      doc.css('li').each do |li|
        anchors = own_anchors(li)
        asterisk_links = anchors.select { |a| a.text =~ /\A[[:space:]]*\*[[:space:]]*\z/ }
        inline_anchors = anchors - asterisk_links
        backup_href = asterisk_links.map { |a| a['href'] }.find(&:present?)
        li['data-file-link'] = backup_href if backup_href.present?

        if backup_href.present? || inline_anchors.present?
          # Inline (non-asterisk) hrefs are the citation's own links and serve as
          # the strongest join key back to the LLM-parsed citation.
          inline_hrefs = inline_anchors.filter_map { |a| a['href'].presence }
          @source_items << {
            backup_href: backup_href,
            anchors: inline_anchors.map { |a| { text: a.text.squish, href: a['href'] } },
            inline_hrefs: inline_hrefs.reject { |h| h.end_with?('.php') || h.start_with?('#') },
            text: own_text(li)
          }
        end

        next if asterisk_links.empty?

        modified = true
        asterisk_links.each(&:remove)
      end
      modified ? doc.to_html : html
    end

    # Anchors belonging to this <li> itself, excluding those of any nested <li>.
    # Legacy pages nest a sub-list of citations inside the <li> of the work they
    # are about, so a plain descendant selector would credit an inner citation's
    # asterisk link (and its inline links) to the outer <li> — and, since the
    # anchor is then removed, the inner <li> would never be recorded at all.
    def own_anchors(list_item)
      list_item.css('a').select { |a| a.ancestors('li').first == list_item }
    end

    # Text of this <li> without the text of any nested <li>, so that match_by_text
    # cannot match a nested citation's title against its containing work's <li>.
    def own_text(list_item)
      copy = list_item.dup
      copy.css('li').each(&:remove)
      normalize_text(copy.text)
    end

    # Deterministically assign backup_url to the citation each asterisk link came
    # from, since the LLM frequently omits it. Each backup is assigned at most
    # once, preferring an exact match on the citation's inline link and falling
    # back to a title/text containment match.
    def recover_backup_urls(citations)
      assigned = Set.new
      @source_items.each do |item|
        next if item[:backup_href].blank?

        citation = match_source_item(citations, item, assigned)
        next if citation.nil?

        citation.backup_url = item[:backup_href]
        assigned << citation.object_id
      end
    end

    # Restores the inline links of each source <li> that the LLM did not report, as text→link
    # pairs on the citation it came from. Links already stored in a column of their own (the
    # citation's link or backup file) or as one of its authors are skipped.
    def assign_text_links(citations)
      # Mirrors the guard ParsePersonWork uses for title_links/comment_links: skip quietly on an
      # environment whose lex_citations table has not been migrated yet, rather than failing the
      # whole ingestion.
      return unless LexCitation.new.respond_to?(:text_links=)

      assigned = Set.new
      @source_items.each do |item|
        next if item[:anchors].empty?

        citation = match_source_item(citations, item, assigned)
        next if citation.nil?

        assigned << citation.object_id
        links = item[:anchors].filter_map { |anchor| text_link_for(citation, anchor) }
        citation.text_links = links.uniq { |link| link['text'] }.presence
      end
    end

    def text_link_for(citation, anchor)
      text = anchor[:text]
      href = anchor[:href]
      return nil if text.blank? || href.blank?
      return nil if already_captured?(citation, text, href)

      build_text_link(text, href)
    end

    # True when the anchor is already preserved elsewhere on the citation: as its own link, as its
    # backup file, or as one of its authors (who carry their own entry/link).
    def already_captured?(citation, text, href)
      return true if [citation.link, citation.backup_url].compact_blank
                                                         .any? { |url| normalize_url(url) == normalize_url(href) }

      citation.authors.any? do |author|
        (author.link.present? && normalize_url(author.link) == normalize_url(href)) ||
          (author.entry.present? && author.entry.id == href_entry_id(href)) ||
          (author.display_name.present? && normalize_text(author.display_name) == normalize_text(text))
      end
    end

    # Finds the citation a source <li> was parsed into: preferring an exact match on the
    # citation's inline link, and falling back to a title/text containment match. Each citation is
    # matched at most once per pass.
    def match_source_item(citations, item, assigned)
      match_by_link(citations, item, assigned) || match_by_text(citations, item, assigned)
    end

    def match_by_link(citations, item, assigned)
      return nil if item[:inline_hrefs].empty?

      hrefs = item[:inline_hrefs].map { |h| normalize_url(h) }
      citations.find do |c|
        c.link.present? && assigned.exclude?(c.object_id) && hrefs.include?(normalize_url(c.link))
      end
    end

    # Fallback: pick the not-yet-assigned citation whose (sufficiently long)
    # title appears within the source <li> text. Longest title wins to avoid
    # matching a short, generic title contained in several entries.
    def match_by_text(citations, item, assigned)
      candidates = citations.select do |c|
        next false if assigned.include?(c.object_id)

        title = normalize_text(c.title)
        title.length >= 8 && item[:text].include?(title)
      end
      candidates.max_by { |c| normalize_text(c.title).length }
    end

    def normalize_url(url)
      url&.strip&.chomp('/')
    end

    def normalize_text(text)
      return '' if text.blank?

      text.gsub(/[[:punct:]]/, ' ').gsub(/\s+/, ' ').strip
    end
  end
end
