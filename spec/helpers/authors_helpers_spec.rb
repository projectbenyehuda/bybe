# frozen_string_literal: true

require 'rails_helper'

describe AuthorsHelper do
  describe '.manifestation_label' do
    subject(:result) { helper.manifestation_label(manifestation, role, authority.id) }

    let(:authority) { create(:authority) }

    context 'when the role is author' do
      let(:role) { 'author' }
      let(:manifestation) { create(:manifestation, author: authority, orig_lang: 'he') }

      context 'when the authority is the only author' do
        it 'returns only the title' do
          expect(result).to eq(manifestation.title)
        end
      end

      context 'when the manifestation has translators' do
        let(:translator) { create(:authority) }
        let(:manifestation) { create(:manifestation, author: authority, translator: translator, orig_lang: 'ru') }

        it 'returns the title with translators string' do
          expect(result).to eq("#{manifestation.title} #{I18n.t(:translated_by)} #{translator.name}")
        end
      end

      context 'when the authority is not the only author' do
        let(:other_authority) { create(:authority) }

        let(:authors_string) { [authority.name, other_authority.name].sort.join(', ') }

        before do
          manifestation.expression.work.involved_authorities.create!(role: :author, authority: other_authority)
        end

        it 'returns the title with authors string' do
          expect(result).to eq("#{manifestation.title} / #{authors_string}")
        end
      end
    end

    context 'when the role is translator' do
      let(:role) { 'translator' }
      let(:manifestation) { create(:manifestation, author: authority, orig_lang: 'de', translator: authority) }
      let(:author) { manifestation.authors.first }

      context 'when the authority is the only translator' do
        it 'returns the title with authors string' do
          expect(result).to eq("#{manifestation.title} / #{author.name}")
        end
      end

      context 'when the manifestation has multiple translators' do
        let(:other_translator) { create(:authority) }
        let(:translators_string) { [authority.name, other_translator.name].sort.join(', ') }

        before do
          manifestation.expression.involved_authorities.create!(role: :translator, authority: other_translator)
        end

        it 'returns the title with authors and translators string' do
          expect(result).to eq("#{manifestation.title} / #{author.name} / #{translators_string}")
        end
      end
    end

    context 'when role is editor' do
      # Same logic should be used for all other roles like illustrator, etc.
      let(:role) { 'editor' }
      let(:manifestation) { create(:manifestation, editor: authority, orig_lang: 'he') }
      let(:author) { manifestation.authors.first }

      context 'when the authority is the only editor' do
        it 'returns the title with author string' do
          expect(result).to eq("#{manifestation.title} / #{author.name}")
        end
      end

      context 'when the authority is not the only editor' do
        let(:other_editor) { create(:authority) }

        let(:editors_string) { [authority.name, other_editor.name].sort.join(', ') }

        before do
          manifestation.expression.involved_authorities.create!(role: :editor, authority: other_editor)
        end

        it 'returns the title with author and editors string' do
          expect(result).to eq(
            "#{manifestation.title} / #{author.name} #{I18n.t('toc_by_role.made_by.editor')} #{editors_string}"
          )
        end
      end
    end
  end

  describe '.count_toc_nodes_manifestations' do
    include_context 'when authority has several collections'

    subject(:result) do
      tree = GenerateTocTree.call(authority)
      nodes = tree.top_level_nodes.select { |node| node.visible?(role, authority.id, involved_on_collection_level) }
      helper.count_toc_nodes_manifestations(nodes, role, authority.id, involved_on_collection_level)
    end

    context 'when counting author works at collection level' do
      let(:role) { :author }
      let(:involved_on_collection_level) { true }

      it 'returns correct count' do
        # Authority is not involved at collection level in the test data,
        # so this should return 0
        expect(result).to eq(0)
      end
    end

    context 'when counting editor works at collection level' do
      let(:role) { :editor }
      let(:involved_on_collection_level) { true }

      it "returns 0, since an edited collection lists no texts on its editor's page" do
        expect(result).to eq(0)
      end
    end

    context 'when counting translator works at collection level' do
      let(:role) { :translator }
      let(:involved_on_collection_level) { true }

      it 'returns 0, since the authority is credited on the collection but not on the works' do
        # translated_manifestations deliberately carry no translator involvement of their own (see
        # the shared context): the authority is a translator of the *collection* only. Those works
        # are still listed in the TOC, but they are not counted, so this figure keeps agreeing with
        # the metadata card's 'works in the project', which counts direct involvements only.
        expect(result).to eq(0)
      end
    end

    context 'when counting author works at work level' do
      let(:role) { :author }
      let(:involved_on_collection_level) { false }

      it 'returns correct count' do
        # Should count uncollected (2) + top_level (3) = 5 manifestations
        # where authority is author at work level
        expect(result).to eq(uncollected_manifestations.count + top_level_manifestations.count)
      end
    end

    context 'when nodes array is empty' do
      let(:role) { :author }
      let(:involved_on_collection_level) { true }

      it 'returns 0' do
        count = helper.count_toc_nodes_manifestations([], role, authority.id, involved_on_collection_level)
        expect(count).to eq(0)
      end
    end
  end

  describe '.toc_genre_counts' do
    subject(:result) do
      RefreshUncollectedWorksCollection.call(authority)
      helper.toc_genre_counts(GenerateTocTree.call(authority.reload).top_level_nodes, authority.id).to_h
    end

    let(:authority) { create(:authority) }
    let(:other_author) { create(:authority) }
    let(:own_volume) { create(:collection, collection_type: :volume) }
    let(:edited_volume) { create(:collection, collection_type: :volume) }

    before do
      create(:involved_authority, authority: authority, item: own_volume, role: :author)
      create(:involved_authority, authority: authority, item: edited_volume, role: :editor)

      # listed: two poems in the authority's own volume, one prose work left uncollected
      create_list(:manifestation, 2, author: authority, genre: 'poetry', collections: [own_volume])
      create(:manifestation, author: authority, genre: 'prose')
      # listed (as an unlinked title), but not counted: unpublished
      create(:manifestation, author: authority, genre: 'prose', status: :unpublished, collections: [own_volume])
      # not listed: credited on the text as editor, inside a volume the authority edited, which is shown
      # collapsed (title only) on the editor's page
      create(:manifestation, author: other_author, editor: authority, genre: 'letters', orig_lang: 'he',
                             collections: [edited_volume])
    end

    it 'counts only the published works the TOC lists' do
      expect(result).to eq('poetry' => 2, 'prose' => 1)
    end

    it 'counts a work listed under several roles once' do
      poem = own_volume.collection_items.first.item
      create(:involved_authority, authority: authority, item: poem.expression, role: :editor)
      expect(result).to eq('poetry' => 2, 'prose' => 1)
    end

    it 'orders genres in the systemwide genre order, not by count' do
      create_list(:manifestation, 3, author: authority, genre: 'drama', collections: [own_volume])
      expect(result.keys).to eq(%w(poetry prose drama))
    end
  end

  describe '.toc_work_level_label' do
    subject(:label) do
      I18n.with_locale(:he) do
        helper.toc_work_level_label(toc_role_sections[:work_level], 'author', authority)
      end
    end

    let(:authority) { create(:authority, gender: 'female') }
    let(:other_authority) { create(:authority) }
    let(:toc_role_sections) do
      helper.toc_role_sections(GenerateTocTree.call(authority).top_level_nodes, 'author', authority.id)
    end

    # a periodical holding one issue with one of the authority's works in it
    def periodical_with_own_work(periodical_editors: [], issue_editors: [])
      work = create(:manifestation, author: authority)
      issue = create(:collection, collection_type: :periodical_issue, editors: issue_editors, manifestations: [work])
      create(:collection, collection_type: :periodical, editors: periodical_editors, included_collections: [issue])
    end

    def others_volume_with_own_work
      create(:collection, collection_type: :volume, authors: [other_authority],
                          manifestations: [create(:manifestation, author: authority)])
    end

    context 'when the section holds only titles by others' do
      before { others_volume_with_own_work }

      it { is_expected.to eq('בכותרים של אחרים') }
    end

    context 'when the section holds only periodicals the authority edits' do
      before { periodical_with_own_work(periodical_editors: [authority]) }

      it { is_expected.to eq('כותרים בעריכתה') }

      context 'when the authority is male' do
        let(:authority) { create(:authority, gender: 'male') }

        it { is_expected.to eq('כותרים בעריכתו') }
      end
    end

    context 'when the authority edits the issue rather than the periodical' do
      before { periodical_with_own_work(issue_editors: [authority]) }

      it { is_expected.to eq('כותרים בעריכתה') }
    end

    context 'when the section holds a periodical edited by somebody else' do
      before { periodical_with_own_work(periodical_editors: [other_authority]) }

      it { is_expected.to eq('בכותרים של אחרים') }
    end

    context 'when the section holds both edited periodicals and titles by others' do
      before do
        periodical_with_own_work(periodical_editors: [authority])
        others_volume_with_own_work
      end

      it { is_expected.to eq('בכותרים של אחרים ובכתבי עת') }
    end
  end

  describe '.compact_authorities_line' do
    subject(:result) { helper.compact_authorities_line(manifestation, authority.id) }

    let(:authority) { create(:authority) }

    context 'when the authority is the work\'s only author' do
      let(:manifestation) { create(:manifestation, author: authority, orig_lang: 'he') }

      it 'says nothing, the page itself being the attribution' do
        expect(result).to eq('')
      end
    end

    context 'when the work has another author besides the authority' do
      let(:manifestation) { create(:manifestation, author: authority, orig_lang: 'he') }
      let(:other_authority) { create(:authority) }

      before do
        manifestation.expression.work.involved_authorities.create!(role: :author, authority: other_authority)
      end

      it 'names both, with their role' do
        expected = [authority, other_authority].sort_by(&:name)
                                               .map { |au| "#{au.name} (#{helper.textify_role('author', au.gender)})" }
        expect(result).to eq(expected.join(', '))
      end
    end

    context 'when the work has other roles besides the authority\'s' do
      let(:translator) { create(:authority) }
      let(:manifestation) { create(:manifestation, author: authority, translator: translator, orig_lang: 'ru') }

      it 'names them on one line, in the roles presentation order' do
        expect(result).to eq("#{translator.name} (#{helper.textify_role('translator', translator.gender)})")
      end

      context 'when the authority is the sole translator of someone else\'s work' do
        let(:author) { create(:authority) }
        let(:manifestation) { create(:manifestation, author: author, translator: authority, orig_lang: 'ru') }

        it 'names the author but omits the authority' do
          expect(result).to eq("#{author.name} (#{helper.textify_role('author', author.gender)})")
        end
      end
    end
  end

  describe '.toc_sort_options' do
    subject(:groups) { helper.toc_sort_options }

    let(:values) { groups.to_h.transform_values { |options| options.map(&:last) } }

    it 'groups the grouped-layout sorts under "titles" and the flat sorts under "works"' do
      expect(groups.map(&:first)).to eq([I18n.t('toc_sort.titles'), I18n.t('toc_sort.works')])
      expect(values[I18n.t('toc_sort.titles')]).to eq(%w(colls colls_desc colls_abc))
      expect(values[I18n.t('toc_sort.works')]).to eq(
        %w(title popularity_desc popularity_asc pubdate_asc pubdate_desc
           creation_date_asc creation_date_desc upload_date_asc upload_date_desc)
      )
    end

    # The TOC scripts tell grouped from flat sorts by the 'colls' value prefix.
    it 'gives only the titles group values starting with "colls"' do
      expect(values[I18n.t('toc_sort.titles')]).to all(start_with('colls'))
      expect(values[I18n.t('toc_sort.works')]).to all(satisfy { |v| !v.start_with?('colls') })
    end
  end
end
