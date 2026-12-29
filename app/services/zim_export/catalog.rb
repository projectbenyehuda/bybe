# frozen_string_literal: true

module ZimExport
  # Decides what goes into the public-domain ZIM export, and knows how the exported texts,
  # collections and authorities relate to each other. All metadata is loaded up front, in a handful
  # of queries, so that rendering tens of thousands of pages needs no further ones.
  #
  # The rights rule: a text is exported only if it is published, its expression is marked public
  # domain, *and* every authority credited on it (in any role) is public domain too. Texts marked
  # public domain that fail the last condition are listed in #held_back, for editors to look into.
  class Catalog
    Text = Struct.new(:id, :title, :sort_title, :expression_id, :work_id, :genre, :source_edition, :date,
                      :credits, keyword_init: true)
    Credit = Struct.new(:authority_id, :role)
    HeldBack = Struct.new(:text, :authorities)
    Collection = Struct.new(:id, :title, :subtitle, :type, :publisher_line, :pub_year, :credits, keyword_init: true)
    Item = Struct.new(:id, :type, :item_id, :alt_title, :markdown, keyword_init: true)

    # Paratexts (forewords, notes etc. stored on the collection itself) carry no rights information.
    # By default they are exported only where nothing suggests a problem: in collections with no
    # held-back or copyrighted texts, and whose own credited authorities are all public domain.
    # Set to true to export all of them.
    EXPORT_ALL_PARATEXTS = false

    HEBREW_LETTERS = %w(א ב ג ד ה ו ז ח ט י כ ל מ נ ס ע פ צ ק ר ש ת).freeze
    FINAL_LETTERS = 'ךםןףץ'
    ORDINARY_FORMS = 'כמנפצ'
    OTHER_LETTER = :other
    LETTERS = [*HEBREW_LETTERS, OTHER_LETTER].freeze

    MAX_DEPTH = 10 # of nested collections; far more than real data has

    attr_reader :texts, :held_back, :authorities

    def initialize
      load_credits
      load_texts
      load_collections
      load_authorities
    end

    def text(id)
      @texts[id]
    end

    def collection(id)
      @collections[id]
    end

    def authority(id)
      @authorities[id]
    end

    def text_page?(id)
      @texts.key?(id)
    end

    # Series nested in another collection are shown within it rather than on a page of their own
    def collection_page?(id)
      collection = @collections[id]
      return false if collection.nil? || collection.type == 'uncollected' || text_ids(id).empty?

      collection.type != 'series' || @parents[['Collection', id]].blank?
    end

    def authority_page?(id)
      @texts_by_authority.key?(id) && @authorities[id].published? && !@authorities[id].pageless?
    end

    def collection_ids
      @collections.keys.select { |id| collection_page?(id) }
    end

    def authority_ids
      @authorities.keys.select { |id| authority_page?(id) }
    end

    def items(collection_id)
      @items[collection_id] || []
    end

    # Exported texts in a collection, at any depth, in reading order
    def text_ids(collection_id)
      contents(collection_id).first
    end

    # Number of texts listed in a collection, at any depth, that are not exported
    def omitted_count(collection_id)
      contents(collection_id).last
    end

    # Title of a text that is not exported but should still be mentioned where a collection lists it;
    # nil for deprecated texts, which the site does not list either
    def omitted_title(manifestation_id)
      @omitted_titles[manifestation_id]
    end

    def paratexts_exported?(collection_id)
      EXPORT_ALL_PARATEXTS ||
        (omitted_count(collection_id).zero? && non_public_domain(collection(collection_id).credits).empty?)
    end

    # The collections having pages of their own through which a text is reached, nearest ones first
    def collections_of(text_id)
      (@collections_of ||= {})[text_id] ||= page_collections('Manifestation', text_id)
    end

    # @return [Array<Text, nil>] the texts before and after the given one in the given collection
    def neighbours(text_id, collection_id)
      ids = text_ids(collection_id)
      index = (positions(collection_id)[text_id] if collection_id)
      return [nil, nil] if index.nil?

      [index.zero? ? nil : text(ids[index - 1]), text(ids[index + 1])]
    end

    # @return [Hash{String => Array<Text>}] by role, in presentation order
    def texts_by_role(authority_id)
      by_role = (@texts_by_authority[authority_id] || []).group_by(&:first)
      InvolvedAuthority::ROLES_PRESENTATION_ORDER.filter_map do |role|
        [role, by_role[role].map(&:last).uniq] if by_role.key?(role)
      end.to_h
    end

    def text_count(authority_id)
      (@texts_by_authority[authority_id] || []).map { |_role, text| text.id }.uniq.size
    end

    def credited?(collection_id, authority_id, role)
      collection(collection_id).credits.include?(Credit.new(authority_id, role))
    end

    # @return [Hash] letter => texts, each sorted; every letter is present, even if it has no texts
    def texts_by_letter
      @texts_by_letter ||= group_by_letter(@texts.values, &:sort_title)
    end

    def authorities_by_letter
      @authorities_by_letter ||= group_by_letter(listed_authorities) { |authority| sort_name(authority) }
    end

    # @return [Hash] period (nil if unknown) => sorted authorities, in chronological order
    def authorities_by_period
      groups = sorted(listed_authorities) { |authority| sort_name(authority) }
               .group_by { |authority| authority.person&.period }
      [*Person.periods.keys, nil].select { |period| groups.key?(period) }.index_with { |period| groups[period] }
    end

    # What a title or a name is sorted by: its letters and digits alone, without nikkud, and with final
    # letters in their ordinary form
    def self.sort_key(string)
      # strip_nikkud returns nil for an empty string
      string.to_s.strip_nikkud.to_s.gsub(/[^\p{L}\p{N}]/, '').tr(FINAL_LETTERS, ORDINARY_FORMS).downcase
    end

    private

    def load_credits
      @credits = InvolvedAuthority.pluck(:item_type, :item_id, :authority_id, :role)
                                  .each_with_object({}) do |(type, id, authority_id, role), credits|
        (credits[[type, id]] ||= []) << Credit.new(authority_id, role)
      end
      @non_public_domain_ids = Authority.where.not(intellectual_property: :public_domain).pluck(:id).to_set
    end

    def load_texts
      marked = Manifestation.all_published.joins(expression: :work)
                            .merge(Expression.intellectual_property_public_domain)
                            .order(:id)
                            .pluck(:id, :title, :sort_title, 'expressions.id', 'works.id', 'works.genre',
                                   'expressions.source_edition', 'expressions.date')
                            .map { |values| build_text(values) }
      exported, @held_back = marked.partition { |text| non_public_domain(text.credits).empty? }
      @texts = exported.index_by(&:id)
      @texts_by_authority = {}
      exported.each do |text|
        text.credits.each { |credit| (@texts_by_authority[credit.authority_id] ||= []) << [credit.role, text] }
      end
    end

    def build_text(values)
      text = Text.new(Text.members.zip(values).to_h)
      text.credits = (credits_of('Work', text.work_id) + credits_of('Expression', text.expression_id)).uniq
      text
    end

    def load_collections
      @collections = ::Collection.pluck(:id, :title, :subtitle, :collection_type, :publisher_line, :pub_year)
                                 .to_h do |values|
        collection = Collection.new(Collection.members.zip(values).to_h)
        collection.credits = credits_of('Collection', collection.id)
        [collection.id, collection]
      end
      @parents = {}
      @items = CollectionItem.order(:seqno, :id)
                             .pluck(:collection_id, :id, :item_type, :item_id, :alt_title, :markdown)
                             .group_by(&:first)
      @items.each do |collection_id, rows|
        rows.map! do |_, *values|
          item = Item.new(Item.members.zip(values).to_h)
          (@parents[[item.type, item.item_id]] ||= []) << collection_id if item.item_id
          item
        end
      end
      @omitted_titles = Manifestation.where.not(status: :deprecated).where.not(id: @texts.keys).pluck(:id, :title).to_h
    end

    def load_authorities
      collection_credits = @collections.values.flat_map(&:credits)
      ids = (@texts_by_authority.keys + collection_credits.map(&:authority_id) +
             @held_back.flat_map { |text| text.credits.map(&:authority_id) }).uniq
      @authorities = Authority.where(id: ids).preload(:person).index_by(&:id)
      @held_back = @held_back.map do |text|
        HeldBack.new(text, non_public_domain(text.credits).map { |credit| @authorities[credit.authority_id] }.uniq)
      end
    end

    def credits_of(type, id)
      @credits[[type, id]] || []
    end

    def non_public_domain(credits)
      credits.select { |credit| @non_public_domain_ids.include?(credit.authority_id) }
    end

    # @return [Array(Array<Integer>, Integer)] ids of exported texts, and the number of the omitted ones
    def contents(collection_id, depth = 0)
      (@contents ||= {})[collection_id] ||= begin
        ids = []
        omitted = 0
        items(collection_id).each do |item|
          if item.type == 'Manifestation' && text_page?(item.item_id)
            ids << item.item_id
          elsif item.type == 'Manifestation' && omitted_title(item.item_id)
            omitted += 1
          elsif item.type == 'Collection' && depth < MAX_DEPTH
            nested_ids, nested_omitted = contents(item.item_id, depth + 1)
            ids.concat(nested_ids)
            omitted += nested_omitted
          end
        end
        [ids.uniq, omitted]
      end
    end

    def positions(collection_id)
      (@positions ||= {})[collection_id] ||= text_ids(collection_id).each_with_index.to_h
    end

    def page_collections(type, id, depth = 0)
      return [] if depth > MAX_DEPTH

      (@parents[[type, id]] || []).flat_map do |parent_id|
        collection_page?(parent_id) ? [parent_id] : page_collections('Collection', parent_id, depth + 1)
      end.uniq
    end

    def listed_authorities
      authority_ids.map { |id| @authorities[id] }
    end

    def sort_name(authority)
      authority.sort_name.presence || authority.name
    end

    def group_by_letter(records, &title)
      groups = sorted(records, &title).group_by do |record|
        letter = self.class.sort_key(title.call(record))[0]
        HEBREW_LETTERS.include?(letter) ? letter : OTHER_LETTER
      end
      LETTERS.index_with { |letter| groups[letter] || [] }
    end

    def sorted(records, &title)
      records.sort_by { |record| [self.class.sort_key(title.call(record)), record.id] }
    end
  end
end
