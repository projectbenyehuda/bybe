# frozen_string_literal: true

require 'rails_helper'

describe CollectionItem do
  describe 'Validations' do
    subject(:result) { collection_item.valid? }

    let(:collection_item) { build(:collection_item, collection: collection, item: item) }
    let(:collection) { create(:collection) }

    describe '#ensure_no_cycles' do
      context 'when item is an Manifestation' do
        let(:item) { create(:manifestation) }

        it { is_expected.to be_truthy }
      end

      shared_examples 'fails if cycle is found' do
        it 'fails due to cycle' do
          expect(result).to be false
          expect(collection_item.errors[:collection]).to eq [
            I18n.t('activerecord.errors.models.collection_item.attributes.collection.cycle_found')
          ]
        end
      end

      context 'when item is a collection' do
        context 'when item is the same collection' do
          let(:item) { collection }

          it_behaves_like 'fails if cycle is found'
        end

        context 'when item is another collection' do
          let(:item) { create(:collection) }

          before do
            create(:collection_item, collection: item, item: create(:collection))
          end

          context 'when there is no cycle' do
            it { is_expected.to be_truthy }
          end

          context 'when there is a cycle' do
            before do
              create(:collection_item, collection: item, item: collection)
            end

            it_behaves_like 'fails if cycle is found'
          end
        end
      end
    end

    describe 'alt_title and markdown presence' do
      let(:collection) { create(:collection) }

      context 'with a placeholder' do
        let(:collection_item) { build(:collection_item, collection: collection, item: nil) }

        it 'requires a title' do
          expect(result).to be false
          expect(collection_item.errors[:alt_title]).to be_present
        end
      end

      context 'with a markdown placeholder' do
        let(:collection_item) { build(:collection_item, collection: collection, item: nil, markdown: 'a note') }

        it { is_expected.to be true }
      end

      context 'with a paratext' do
        let(:collection_item) do
          build(:collection_item, collection: collection, item: nil, paratext: true, markdown: 'a note')
        end

        it { is_expected.to be true }
      end

      context 'with a paratext without markdown' do
        let(:collection_item) { build(:collection_item, collection: collection, item: nil, paratext: true) }

        it 'requires both the markdown and the title' do
          expect(result).to be false
          expect(collection_item.errors[:markdown]).to be_present
          expect(collection_item.errors[:alt_title]).to be_present
        end
      end
    end
  end

  describe 'keeping CollectionsIndex#items_count up to date' do
    let(:collection) { create(:collection, collection_type: :volume) }
    let(:other_collection) { create(:collection, collection_type: :volume) }
    let(:manifestation) { create(:manifestation) }

    it 'reindexes the collection when an item is added to it' do
      collection
      manifestation
      expect { collection.append_item(manifestation) }
        .to update_index(CollectionsIndex).and_reindex(collection, with: { items_count: 1 })
    end

    # Each collection keeps another published text throughout, so it stays within CollectionsIndex's scope
    # (only collections with a published manifestation are indexed) and is reindexed rather than deleted.
    it 'reindexes the collection when an item is removed from it' do
      create(:collection_item, collection: collection, item: create(:manifestation))
      collection_item = create(:collection_item, collection: collection, item: manifestation)
      expect { collection_item.destroy! }
        .to update_index(CollectionsIndex).and_reindex(collection, with: { items_count: 1 })
    end

    it 'reindexes both collections when an item is moved from one to another' do
      create(:collection_item, collection: collection, item: create(:manifestation))
      create(:collection_item, collection: other_collection, item: create(:manifestation))
      collection_item = create(:collection_item, collection: collection, item: manifestation)
      expect { collection_item.update!(collection: other_collection) }
        .to update_index(CollectionsIndex)
        .and_reindex(collection, with: { items_count: 1 })
        .and_reindex(other_collection, with: { items_count: 2 })
    end

    it 'drops the collection from the index when its last item is removed' do
      collection_item = create(:collection_item, collection: collection, item: manifestation)
      expect { collection_item.destroy! }
        .to update_index(CollectionsIndex).and_delete(collection)
    end
  end

  # CollectionsIndex only holds collections with a published manifestation at any depth, so a change to a
  # sub-collection's items can bring its ancestors into the index, or drop them from it.
  describe 'keeping ancestor collections in CollectionsIndex' do
    let(:grandparent) { create(:collection, collection_type: :series) }
    let(:parent) { create(:collection, collection_type: :series) }
    let(:volume) { create(:collection, collection_type: :volume) }
    let(:manifestation) { create(:manifestation, status: :published) }

    before do
      create(:collection_item, collection: grandparent, item: parent)
      create(:collection_item, collection: parent, item: volume)
    end

    it 'reindexes every ancestor when a published text is added to a nested collection' do
      manifestation
      expect { volume.append_item(manifestation) }
        .to update_index(CollectionsIndex).and_reindex(volume, parent, grandparent)
    end

    it 'drops every ancestor from the index when the last published text is removed from a nested collection' do
      collection_item = create(:collection_item, collection: volume, item: manifestation)
      expect { collection_item.destroy! }
        .to update_index(CollectionsIndex).and_delete(volume, parent, grandparent)
    end

    it 'reindexes the new ancestors when a collection holding a published text is nested into another' do
      standalone = create(:collection, collection_type: :volume)
      create(:collection_item, collection: standalone, item: manifestation)
      expect { create(:collection_item, collection: volume, item: standalone) }
        .to update_index(CollectionsIndex).and_reindex(volume, parent, grandparent)
    end

    it 'reindexes the ancestors on both sides when an item moves between nested collections' do
      other_series = create(:collection, collection_type: :series)
      other_volume = create(:collection, collection_type: :volume)
      create(:collection_item, collection: other_series, item: other_volume)
      collection_item = create(:collection_item, collection: volume, item: manifestation)
      expect { collection_item.update!(collection: other_volume) }
        .to update_index(CollectionsIndex)
        .and_reindex(other_volume, other_series)
        .and_delete(volume, parent, grandparent)
    end
  end

  describe '#to_html' do
    context 'when item is present' do
      let(:collection_item) { build(:collection_item, item: manifestation) }
      let(:manifestation) { create(:manifestation) }

      it 'delegates to item.to_html' do
        allow(manifestation).to receive(:to_html).and_return('<p>Item HTML</p>')
        expect(collection_item.to_html).to eq('<p>Item HTML</p>')
        expect(manifestation).to have_received(:to_html)
      end
    end

    context 'when item is nil (paratext)' do
      let(:collection_item) { build(:collection_item, item: nil, markdown: markdown) }

      context 'when markdown is blank' do
        let(:markdown) { '' }

        it 'returns empty string' do
          expect(collection_item.to_html).to eq('')
        end
      end

      context 'when markdown contains external links' do
        let(:markdown) { 'Check [this link](https://example.com) and [another](http://test.org)' }

        it 'adds target="_blank" to external links' do
          html = collection_item.to_html
          expect(html).to include('target="_blank"')
          expect(html).to include('href="https://example.com"')
          expect(html).to include('href="http://test.org"')
        end
      end

      context 'when markdown contains internal anchor links' do
        let(:markdown) { 'See [section](#anchor) for details' }

        it 'does not add target="_blank" to internal anchor links' do
          html = collection_item.to_html
          expect(html).to include('href="#anchor"')
          expect(html).not_to include('target="_blank"')
        end
      end

      context 'when markdown contains mixed links' do
        let(:markdown) { '[External](https://example.com) and [internal](#anchor)' }

        it 'adds target="_blank" only to external links' do
          html = collection_item.to_html
          # External link should have target="_blank"
          expect(html).to match(%r{<a [^>]*href="https://example.com"[^>]*target="_blank"[^>]*>})
          # Internal link should not
          expect(html).to match(/<a (?![^>]*target="_blank")[^>]*href="#anchor"[^>]*>/)
        end
      end
    end
  end
end
