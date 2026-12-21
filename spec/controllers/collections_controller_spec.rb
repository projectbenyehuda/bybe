# frozen_string_literal: true

require 'rails_helper'

describe CollectionsController do
  let(:collection) do
    create(
      :collection,
      manifestations: create_list(:manifestation, 3),
      included_collections: create_list(:collection, 2)
    )
  end

  describe '#show' do
    subject! { get :show, params: { id: collection.id } }

    it { is_expected.to be_successful }

    context 'when collection and subcollections contains a single manifestation' do
      let(:manifestation) { create(:manifestation) }

      let(:subcollection) do
        create(:collection, manifestations: [manifestation])
      end

      let(:collection) do
        create(:collection, included_collections: [subcollection])
      end

      # The redirect names the collection it came from, so the text page shows it as the parent
      # (with its cover and citations) even when the text belongs to several collections.
      it { is_expected.to redirect_to manifestation_path(manifestation, parent_collection_id: collection.id) }
    end

    context 'when collection is a series with a volume ancestor' do
      let(:volume) { create(:collection, collection_type: :volume) }
      let(:collection) do
        series = create(:collection, collection_type: :series, manifestations: create_list(:manifestation, 2))
        volume.append_item(series)
        series
      end

      it { is_expected.to redirect_to collection_path(volume.id) }
    end

    context 'when collection is a series nested under a series under a volume' do
      let(:volume) { create(:collection, collection_type: :volume) }
      let(:collection) do
        inner = create(:collection, collection_type: :series, manifestations: create_list(:manifestation, 2))
        outer = create(:collection, collection_type: :series)
        outer.append_item(inner)
        volume.append_item(outer)
        inner
      end

      it 'bubbles up to the nearest volume/issue ancestor' do
        expect(response).to redirect_to(collection_path(volume.id))
      end
    end

    context 'when collection is a series with no volume/issue ancestor' do
      let(:collection) do
        create(:collection, collection_type: :series, manifestations: create_list(:manifestation, 2))
      end

      it { is_expected.to be_successful }
    end

    context 'when collection is an uncollected-works collection' do
      let(:authority) { create(:authority) }
      let(:collection) do
        coll = create(:collection, :uncollected)
        authority.update!(uncollected_works_collection: coll)
        coll
      end

      it { is_expected.to redirect_to authority_path(authority) }
    end

    context 'when collection is not periodical' do
      let(:collection_type) { (Collection.collection_types.keys - %w(periodical volume_series) - Collection::SYSTEM_TYPES).sample }

      context 'when collection contains several manifestations' do
        let(:collection) do
          create(
            :collection,
            collection_type: collection_type,
            manifestations: create_list(:manifestation, 2)
          )
        end

        it 'marks manifestation divs as proofable' do
          expect(response.body).to have_css('.by-card-v02.proofable', count: 2)
          collection.collection_items.each do |ci|
            expect(response.body).to have_css(
              ".proofable[data-item-id='#{ci.item_id}'][data-item-type='Manifestation']"
            )
          end
        end
      end

      context 'when collection contains nested collections with manifestations' do
        let(:nested_manifestation) { create(:manifestation, title: 'Nested Manifestation') }
        let(:nested_collection) do
          create(:collection, title: 'Nested Collection', manifestations: [nested_manifestation])
        end
        let(:collection) do
          create(
            :collection,
            collection_type: collection_type,
            included_collections: [nested_collection],
            manifestations: [create(:manifestation)]
          )
        end

        it 'marks all items as proofable and adds markers for nested manifestations' do
          # The sub-collection header, nested manifestation, and top-level manifestation should all be proofable
          expect(response.body).to have_css('.by-card-v02.proofable', count: 3)
          # The nested collection should be proofable
          collection_item = collection.collection_items.find { |ci| ci.item_type == 'Collection' }
          expect(response.body).to have_css(
            ".proofable[data-item-id='#{collection_item.item_id}'][data-item-type='Collection']"
          )
          # The nested manifestation should be proofable as its own card
          expect(response.body).to have_css(
            ".proofable[data-item-id='#{nested_manifestation.id}'][data-item-type='Manifestation']"
          )
        end
      end
    end

    context 'when a sub-collection is a series (sub-volume)' do
      let(:series) do
        create(:collection, title: 'My Sub Series', collection_type: :series,
                            manifestations: create_list(:manifestation, 2))
      end
      let(:collection) do
        create(:collection, collection_type: :volume, included_collections: [series],
                            manifestations: [create(:manifestation)])
      end

      it 'shows the series title in the card header but not as a clickable link' do
        expect(response.body).to have_css('.by-card-header-v02 .headline-1-v02', text: 'My Sub Series')
        expect(response.body).not_to have_css('.by-card-header-v02 a', text: 'My Sub Series')
      end

      it 'renders a stable anchor for the sub-collection so search results can jump to it' do
        series_item = collection.collection_items.find { |ci| ci.item_type == 'Collection' }
        expect(response.body).to have_css("a[name='collection_#{series_item.item_id}']", visible: :all)
      end
    end

    context 'when a sub-collection is a volume (still clickable)' do
      let(:inner_volume) do
        create(:collection, title: 'My Sub Volume', collection_type: :volume,
                            manifestations: create_list(:manifestation, 2))
      end
      let(:collection) do
        create(:collection, collection_type: :volume_series, included_collections: [inner_volume])
      end

      it 'shows the volume title as a clickable link' do
        expect(response.body).to have_css('a', text: 'My Sub Volume')
      end
    end

    context 'when the collection is a periodical (#1778)' do
      let(:issue) do
        create(:collection, title: 'Issue Nine', collection_type: :periodical_issue,
                            manifestations: create_list(:manifestation, 2))
      end
      let(:collection) do
        create(:collection, collection_type: :periodical, included_collections: [issue])
      end

      it "links each issue's title in the contents list to that issue's page" do
        expect(response.body).to have_css(
          ".by-card-header-v02 .headline-1-v02 a[href='#{collection_path(issue)}']", text: 'Issue Nine'
        )
      end
    end

    context 'when collection contains non-published manifestations' do
      let(:published_manifestation) { create(:manifestation, title: 'Published Work', status: :published) }
      let(:unpublished_manifestation) { create(:manifestation, title: 'Unpublished Work', status: :unpublished) }
      let(:nonpd_manifestation) { create(:manifestation, title: 'NonPD Work', status: :nonpd) }
      let(:deprecated_manifestation) { create(:manifestation, title: 'Deprecated Work', status: :deprecated) }

      let(:collection) do
        create(:collection, collection_type: 'volume').tap do |coll|
          coll.collection_items.create!(item: published_manifestation, seqno: 1)
          coll.collection_items.create!(item: unpublished_manifestation, seqno: 2)
          coll.collection_items.create!(item: nonpd_manifestation, seqno: 3)
          coll.collection_items.create!(item: deprecated_manifestation, seqno: 4)
        end
      end

      it 'shows published and non-deprecated items as cards (excludes deprecated)' do
        expect(response.body).to have_css('.by-card-v02.proofable', count: 3)
      end

      it 'shows the published manifestation as a clickable link' do
        expect(response.body).to have_css(
          "a[href='#{manifestation_path(published_manifestation)}']", text: 'Published Work'
        )
      end

      it 'shows unpublished and nonpd manifestations as unclickable placeholders' do
        expect(response.body).to include('Unpublished Work')
        expect(response.body).to include('NonPD Work')
        expect(response.body).not_to have_css(
          "a[href='#{manifestation_path(unpublished_manifestation)}']"
        )
        expect(response.body).not_to have_css(
          "a[href='#{manifestation_path(nonpd_manifestation)}']"
        )
      end

      it 'excludes deprecated (soft-deleted) manifestations entirely' do
        expect(response.body).not_to include('Deprecated Work')
      end
    end

    context 'when collection is periodical' do
      let(:issues) { create_list(:collection, 3, collection_type: 'periodical_issue') }
      let(:nested_collections) do
        # item of 'other' type should be ignored
        issues + [create(:collection, collection_type: 'other')]
      end

      let(:collection) do
        create(
          :collection,
          collection_type: 'periodical',
          manifestations: create_list(:manifestation, 2),
          included_collections: nested_collections
        )
      end

      it 'renders the thumbnail gallery and issue TOC cards' do
        expect(response.body).to have_css('.periodical-issue-gallery')
        expect(response.body).to have_css('.issue-gallery-item', count: 3)
        expect(response.body).to have_css('.by-card-v02.proofable', count: 3)
      end

      it 'does not render the flat anchor-link list for periodicals' do
        expect(response.body).not_to have_css('.binder-texts-list')
      end
    end

    context 'when collection is volume_series' do
      subject! { get :show, params: { id: collection.id } }

      let(:volumes) { create_list(:collection, 3, collection_type: 'volume') }
      let(:nested_collections) do
        # item of 'other' type should be ignored
        volumes + [create(:collection, collection_type: 'other')]
      end

      let(:collection) do
        create(
          :collection,
          collection_type: 'volume_series',
          manifestations: create_list(:manifestation, 2),
          included_collections: nested_collections
        )
      end

      it 'marks volume divs as proofable (like periodicals)' do
        expect(response.body).to have_css('.by-card-v02.proofable', count: 3)
        collection.collection_items.select { |ci| volumes.include?(ci.item) }.each do |ci|
          expect(response.body).to have_css(".proofable[data-item-id='#{ci.item_id}'][data-item-type='Collection']")
        end
      end
    end

    context 'when a volume_series holds volumes of a single text each' do
      subject! { get :show, params: { id: collection.id } }

      let(:sole_text) { create(:manifestation, title: 'The Only Text') }
      let(:one_text_volume) do
        create(:collection, title: 'The Only Text', collection_type: 'volume', manifestations: [sole_text])
      end
      let(:multi_text_volume) do
        create(:collection, title: 'A Fuller Volume', collection_type: 'volume',
                            manifestations: create_list(:manifestation, 2))
      end
      let(:collection) do
        create(:collection, collection_type: 'volume_series',
                            included_collections: [one_text_volume, multi_text_volume])
      end

      it 'collapses the single-text volume, showing its title only once' do
        card = Capybara.string(response.body).find(".proofable[data-item-id='#{one_text_volume.id}']")
        expect(card).to have_link('The Only Text', href: manifestation_path(sole_text), count: 1)
        expect(card).to have_no_css('.collection_toc')
      end

      it 'still lists the table of contents of a volume holding several texts' do
        card = Capybara.string(response.body).find(".proofable[data-item-id='#{multi_text_volume.id}']")
        expect(card).to have_css('.collection_toc li', count: 2)
      end
    end
  end

  describe '#show with search query parameter' do
    it 'accepts query parameter and renders successfully' do
      get :show, params: { id: collection.id, q: 'search term' }
      expect(response).to be_successful
    end
  end

  describe '#show with translator display in TOC' do
    let(:collection_author) { create(:authority, name: 'Collection Author') }
    let(:collection_translator) { create(:authority, name: 'Collection Translator') }
    let(:work_translator) { create(:authority, name: 'Work Translator') }
    let(:manifestation) do
      create(:manifestation, title: 'Translated Work', markdown: 'Test content for translated work.').tap do |m|
        m.expression.involved_authorities.create!(authority: work_translator, role: 'translator')
      end
    end
    let(:other_manifestation) { create(:manifestation, title: 'Other Work', markdown: 'Test content for other work.') }

    let(:collection) do
      create(:collection, title: 'Test Collection', collection_type: 'volume').tap do |coll|
        coll.involved_authorities.create!(authority: collection_author, role: 'author')
        coll.involved_authorities.create!(authority: collection_translator, role: 'translator')
        coll.collection_items.create!(item: manifestation, seqno: 1)
        coll.collection_items.create!(item: other_manifestation, seqno: 2)
      end
    end

    it 'displays work-specific translators in the TOC' do
      get :show, params: { id: collection.id }
      expect(response).to be_successful

      expect(response.body).to include('Translated Work')
      expect(response.body).to include('Work Translator')
    end

    it 'filters out collection-level translators from individual works' do
      # Add the same translator to the manifestation's expression
      manifestation.expression.involved_authorities.create!(authority: collection_translator, role: 'translator')

      get :show, params: { id: collection.id }
      expect(response).to be_successful

      # The TOC should not show collection_translator name in the item listing
      # since it's already shown at the collection level
      toc_section = response.body.match(%r{binder-texts-list.*?</div>}m).to_s
      expect(toc_section).not_to include("/ #{collection_translator.name}")
    end

    it 'displays both author and translator when both are present' do
      work_author = create(:authority, name: 'Work Author')
      # Add author to expression (not collection level, so it should appear in TOC)
      manifestation.expression.work.involved_authorities.create!(authority: work_author, role: 'author')

      get :show, params: { id: collection.id }
      expect(response).to be_successful

      # Extract the TOC section to verify format
      toc_section = response.body.match(%r{binder-texts-list.*?</div>}m).to_s

      # Should display both author and translator in the TOC
      expect(toc_section).to include('Translated Work')
      expect(toc_section).to include('Work Author')
      expect(toc_section).to include('Work Translator')
    end
  end

  describe '#pby_volumes' do
    let(:authority) { create(:authority, id: Authority::PBY_AUTHORITY_ID) }
    let!(:pby_volume1) do
      create(:collection, collection_type: 'volume', title: 'Volume 1').tap do |vol|
        vol.involved_authorities.create!(authority: authority, role: 'editor')
      end
    end
    let!(:pby_volume2) do
      create(:collection, collection_type: 'volume', title: 'Volume 2').tap do |vol|
        vol.involved_authorities.create!(authority: authority, role: 'editor')
      end
    end
    let!(:other_volume) { create(:collection, collection_type: 'volume', title: 'Other Volume') }

    it 'renders successfully' do
      get :pby_volumes
      expect(response).to be_successful
    end

    it 'assigns pby_volumes' do
      get :pby_volumes
      expect(assigns(:pby_volumes)).to contain_exactly(pby_volume1, pby_volume2)
    end

    it 'assigns pby_volumes_count' do
      get :pby_volumes
      expect(assigns(:pby_volumes_count)).to eq(2)
    end

    it 'orders volumes by title' do
      get :pby_volumes
      expect(assigns(:pby_volumes).pluck(:title)).to eq(['Volume 1', 'Volume 2'])
    end
  end

  describe '#download' do
    let(:manifestation1) { create(:manifestation, title: 'Manifestation 1', markdown: 'Content 1') }
    let(:manifestation2) { create(:manifestation, title: 'Manifestation 2', markdown: 'Content 2') }
    let(:manifestation3) { create(:manifestation, title: 'Manifestation 3', markdown: 'Content 3') }

    let(:collection) do
      create(:collection, title: 'Test Collection').tap do |coll|
        coll.collection_items.create!(item: manifestation1, seqno: 1)
        coll.collection_items.create!(item: manifestation2, seqno: 2)
        coll.collection_items.create!(item: manifestation3, seqno: 3)
      end
    end

    context 'with full collection download' do
      it 'generates downloadable with all manifestations' do
        get :download, params: { collection_id: collection.id, format: 'html', download_scope: 'full' }

        expect(response).to be_redirect
        expect(response.location).to include('rails/active_storage')

        # Verify a downloadable was created and cached
        downloadable = collection.downloadables.find_by(doctype: 'html')
        expect(downloadable).to be_present
        expect(downloadable.stored_file).to be_attached
      end

      it 'records an Ahoy download event carrying the requested format' do
        stub_browser_user_agent
        get :download, params: { collection_id: collection.id, format: 'html', download_scope: 'full' }

        event = Ahoy::Event.find_by(name: 'download')
        expect(event).to be_present
        expect(event.properties).to include('type' => 'Collection', 'id' => collection.id, 'format' => 'html')
      end
    end

    context 'with selective download (partial scope)' do
      it 'generates file without caching' do
        # Request download with only manifestation1 and manifestation3
        get :download, params: {
          collection_id: collection.id,
          format: 'html',
          download_scope: 'partial',
          manifestation_ids: [manifestation1.id, manifestation3.id]
        }

        expect(response).to be_successful
        expect(response.content_type).to eq('text/html; charset=utf-8')
        expect(response.body).to include(collection.title)

        # Verify NO downloadable was created or updated (no caching for partial downloads)
        expect(collection.downloadables.where(doctype: 'html')).to be_empty
      end

      it 'sends a right-to-left ODT' do
        get :download, params: {
          collection_id: collection.id,
          format: 'odt',
          download_scope: 'partial',
          manifestation_ids: [manifestation1.id]
        }

        expect(response).to be_successful

        styles = nil
        Zip::File.open_buffer(StringIO.new(response.body.dup.force_encoding(Encoding::BINARY))) do |zip|
          styles = zip.get_entry('styles.xml').get_input_stream.read
        end
        properties = Nokogiri::XML(styles)
                             .at_xpath('//style:default-style[@style:family="paragraph"]/style:paragraph-properties',
                                       FixOdtDirectionality::NS)

        expect(properties['style:writing-mode']).to eq('rl-tb')
        expect(properties['fo:text-align']).to eq('end')
      end

      it 'sends an intact right-to-left DOCX' do
        get :download, params: {
          collection_id: collection.id,
          format: 'docx',
          download_scope: 'partial',
          manifestation_ids: [manifestation1.id]
        }

        expect(response).to be_successful

        document = nil
        Zip::File.open_buffer(StringIO.new(response.body.dup.force_encoding(Encoding::BINARY))) do |zip|
          document = zip.get_entry('word/document.xml').get_input_stream.read
        end

        expect(document).to include('<w:bidi />')
      end

      it 'does not overwrite existing full collection cache' do
        # First, create a full collection downloadable
        get :download, params: { collection_id: collection.id, format: 'html', download_scope: 'full' }
        full_downloadable = collection.downloadables.find_by(doctype: 'html')
        expect(full_downloadable).to be_present
        full_downloadable_id = full_downloadable.id
        original_blob_id = full_downloadable.stored_file.blob.id

        # Now do a partial download
        get :download, params: {
          collection_id: collection.id,
          format: 'html',
          download_scope: 'partial',
          manifestation_ids: [manifestation1.id]
        }

        # Verify the cached full downloadable still exists with the same blob (wasn't overwritten)
        collection.reload
        cached_downloadable = collection.downloadables.find_by(doctype: 'html')
        expect(cached_downloadable.id).to eq(full_downloadable_id)
        expect(cached_downloadable.stored_file.blob.id).to eq(original_blob_id)
      end
    end
  end

  describe 'editor actions' do
    include_context 'when editor logged in'

    describe '#create' do
      subject(:call) { post :create, params: { collection: collection_params } }

      let(:toc) { create(:toc) }
      let(:publication) { create(:publication) }

      let(:collection_params) do
        {
          title: title,
          sort_title: title,
          subtitle: Faker::Book.title,
          issn: 'new_issn',
          collection_type: 'volume',
          inception: 'new_inception',
          inception_year: 2024,
          publication_id: publication.id,
          toc_id: toc.id,
          toc_strategy: 'default'
        }
      end

      context 'when params are valid' do
        let(:title) { Faker::Book.title }

        it 'creates record' do
          expect { call }.to change(Collection, :count).by(1)
          collection = Collection.order(id: :desc).first
          expect(collection).to have_attributes(collection_params)
        end
      end

      context 'when params are invalid' do
        let(:title) { '' }

        it 'rejects the submission as unprocessable' do
          expect { call }.to not_change(Collection, :count)
          expect(call).to have_http_status(:unprocessable_content)
        end
      end
    end

    describe '#update' do
      subject(:call) { patch :update, params: { id: collection.id, collection: collection_params } }

      let(:toc) { create(:toc) }
      let(:publication) { create(:publication) }

      let(:collection_params) do
        {
          title: title,
          sort_title: title,
          subtitle: Faker::Book.title,
          issn: 'new_issn',
          collection_type: 'volume',
          inception: 'new_inception',
          inception_year: 2024,
          publication_id: publication.id,
          toc_id: toc.id,
          toc_strategy: 'default'
        }
      end

      context 'when params are valid' do
        let(:title) { Faker::Book.title }

        it 'updates record' do
          expect(call).to redirect_to collection
          expect(flash.notice).to eq I18n.t(:updated_successfully)
          collection.reload
          expect(collection).to have_attributes(collection_params)
        end
      end

      context 'when params are invalid' do
        let(:title) { '' }

        it 'rejects the submission as unprocessable' do
          expect(call).to have_http_status(:unprocessable_content)
        end
      end

      context 'when updating description' do
        let(:title) { Faker::Book.title }
        let(:collection_params) do
          {
            title: title,
            description: 'This is a test description for the collection'
          }
        end

        it 'updates the description field' do
          expect(call).to redirect_to collection
          collection.reload
          expect(collection.description).to eq 'This is a test description for the collection'
        end
      end

      context 'when updating credits' do
        let(:title) { Faker::Book.title }
        let(:collection_params) do
          {
            title: title,
            credits: 'Translated by Jane Doe'
          }
        end

        it 'updates the credits field and clears cached_credits' do
          collection.update_column(:cached_credits, 'stale cache')
          expect(call).to redirect_to collection
          collection.reload
          expect(collection.credits).to eq 'Translated by Jane Doe'
          expect(collection.cached_credits).to be_nil
        end
      end
    end

    describe '#destroy' do
      subject(:call) { delete :destroy, params: { id: collection.id } }

      before do
        collection
      end

      it 'removes record' do
        expect { call }.to change(Collection, :count).by(-1)
        expect(call).to redirect_to collections_path
        expect(flash.notice).to eq I18n.t(:deleted_successfully)
      end
    end
  end

  describe '#add_external_link' do
    include_context 'when editor logged in'

    let(:collection) { create(:collection) }

    context 'with valid parameters' do
      it 'creates an external link for the collection' do
        expect do
          post :add_external_link, params: {
            collection_id: collection.id,
            url: 'https://example.com',
            linktype: 'publisher_site',
            description: 'Test Publisher'
          }, format: :js
        end.to change(ExternalLink, :count).by(1)

        link = collection.external_links.last
        expect(link.url).to eq 'https://example.com'
        expect(link.linktype).to eq 'publisher_site'
        expect(link.description).to eq 'Test Publisher'
        expect(link.status).to eq 'approved'
      end

      it 'returns success' do
        post :add_external_link, params: {
          collection_id: collection.id,
          url: 'https://example.com',
          linktype: 'publisher_site',
          description: 'Test Publisher'
        }, format: :js
        expect(response).to be_successful
      end
    end

    describe '#create_periodical_with_issue' do
      subject(:call) do
        post :create_periodical_with_issue, params: params_hash
      end

      context 'when params are valid' do
        let(:params_hash) { { periodical_title: 'Test Periodical', issue_title: 'Issue 1' } }

        it 'creates periodical and first issue' do
          expect { call }.to change(Collection, :count).by(2)

          response_json = response.parsed_body
          expect(response_json['success']).to be true

          periodical = Collection.find(response_json['periodical_id'])
          expect(periodical.title).to eq 'Test Periodical'
          expect(periodical.collection_type).to eq 'periodical'

          issue = Collection.find(response_json['issue_id'])
          expect(issue.title).to eq 'Issue 1'
          expect(issue.collection_type).to eq 'periodical_issue'

          # Check that issue is included in periodical
          expect(periodical.coll_items).to include(issue)
        end
      end

      context 'when periodical title is blank' do
        let(:params_hash) { { periodical_title: '', issue_title: 'Issue 1' } }

        it 'returns error json' do
          expect { call }.to not_change(Collection, :count)
          expect(response).to have_http_status(:unprocessable_content)

          response_json = response.parsed_body
          expect(response_json['success']).to be false
          expect(response_json['error']).to be_present
        end
      end

      context 'when issue title is blank' do
        let(:params_hash) { { periodical_title: 'Test Periodical', issue_title: '' } }

        it 'returns error json' do
          expect { call }.to not_change(Collection, :count)
          expect(response).to have_http_status(:unprocessable_content)

          response_json = response.parsed_body
          expect(response_json['success']).to be false
          expect(response_json['error']).to be_present
        end
      end

      context 'when periodical_title parameter is missing' do
        let(:params_hash) { { issue_title: 'Issue 1' } }

        it 'returns error json' do
          expect { call }.to not_change(Collection, :count)
          expect(response).to have_http_status(:unprocessable_content)

          response_json = response.parsed_body
          expect(response_json['success']).to be false
          expect(response_json['error']).to be_present
        end
      end

      context 'when issue_title parameter is missing' do
        let(:params_hash) { { periodical_title: 'Test Periodical' } }

        it 'returns error json' do
          expect { call }.to not_change(Collection, :count)
          expect(response).to have_http_status(:unprocessable_content)

          response_json = response.parsed_body
          expect(response_json['success']).to be false
          expect(response_json['error']).to be_present
        end
      end
    end
  end

  describe '#remove_external_link' do
    include_context 'when editor logged in'

    let(:collection) { create(:collection) }
    let!(:external_link) do
      create(:external_link, linkable: collection, linktype: :publisher_site, url: 'https://example.com',
                             description: 'Test Publisher')
    end

    it 'removes the external link' do
      expect do
        post :remove_external_link, params: {
          collection_id: collection.id,
          link_id: external_link.id
        }
      end.to change(ExternalLink, :count).by(-1)

      expect(response).to have_http_status(:ok)
    end

    it 'returns error for non-existent link' do
      post :remove_external_link, params: {
        collection_id: collection.id,
        link_id: 999_999
      }

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe '#browse' do
    let(:volume_1) do
      create(:collection, :with_published_manifestation,
             title: 'Alpha Volume', collection_type: :volume, sort_title: 'alpha volume')
    end
    let(:volume_2) do
      create(:collection, :with_published_manifestation,
             title: 'Beta Volume', collection_type: :volume, sort_title: 'beta volume')
    end
    let(:periodical) do
      create(:collection, :with_published_manifestation,
             title: 'Gamma Periodical', collection_type: :periodical, sort_title: 'gamma periodical')
    end
    let(:volume_series) do
      create(:collection, :with_published_manifestation,
             title: 'Delta Volume Series', collection_type: :volume_series, sort_title: 'delta series')
    end
    # A non-browsable type: it is indexed but must never appear in the /collections browse listing.
    let(:series) do
      create(:collection, :with_published_manifestation,
             title: 'Omega Series', collection_type: :series, sort_title: 'omega series')
    end

    before do
      Chewy.massacre
      Chewy.strategy(:atomic) do
        volume_1
        volume_2
        periodical
        volume_series
        series
      end
    end

    after do
      Chewy.massacre
    end

    context 'when requesting HTML' do
      it 'renders the browse template' do
        get :browse
        expect(response).to be_successful
        expect(response).to render_template(:browse)
        # Four browsable collections are indexed; the `series` collection is excluded from the browse listing.
        expect(assigns(:collections).count).to eq(4)
        expect(assigns(:collections).map(&:id)).not_to include(series.id)
        expect(assigns(:collections_list_title)).to be_present
      end
    end

    context 'when requesting JS (AJAX)' do
      it 'renders the JS template' do
        get :browse, format: :js, xhr: true
        expect(response).to be_successful
        expect(response.content_type).to include('text/javascript')
      end

      # Regression: when filters/search shrink the list, the (few) results can render
      # above the current scroll position, leaving the viewport empty. The AJAX JS
      # response must instruct the browser to scroll back to the top.
      it 'instructs the page to scroll back to the top' do
        get :browse, format: :js, xhr: true
        expect(response.body).to include('window.scrollTo(0, 0)')
      end
    end

    context 'with filters' do
      it 'filters by collection type' do
        get :browse, params: { ckb_collection_types: ['volume'] }
        expect(response).to be_successful
        expect(assigns(:collections).map(&:id)).to contain_exactly(volume_1.id, volume_2.id)
      end

      it 'filters by title search' do
        get :browse, params: { search_input: 'Alpha' }
        expect(response).to be_successful
        expect(assigns(:collections).map(&:id)).to contain_exactly(volume_1.id)
      end

      it 'filters by multiple collection types' do
        get :browse, params: { ckb_collection_types: %w(volume volume_series) }
        expect(response).to be_successful
        expect(assigns(:collections).map(&:id)).to contain_exactly(volume_1.id, volume_2.id, volume_series.id)
      end

      it 'drops disallowed types from the active-filter chips and applied filter' do
        get :browse, params: { ckb_collection_types: %w(volume series) }
        expect(response).to be_successful
        chip_ids = assigns(:filters).map { |_label, id, _which| id }
        expect(chip_ids).to include('collection_type_volume')
        expect(chip_ids).not_to include('collection_type_series')
        # only the browsable 'volume' results come back; the disallowed 'series' is ignored
        expect(assigns(:collections).map(&:id)).to contain_exactly(volume_1.id, volume_2.id)
      end
    end

    context 'with sorting' do
      it 'sorts alphabetically by default' do
        get :browse
        expect(assigns(:sort_by)).to eq('alphabetical')
        expect(assigns(:collections).map(&:id)).to eq([volume_1.id, volume_2.id, volume_series.id, periodical.id])
      end

      it 'sorts by popularity when requested' do
        Chewy.strategy(:atomic) do
          volume_1.update!(impressions_count: 100)
          volume_series.update!(impressions_count: 50)
          periodical.update!(impressions_count: 75)
          volume_2.update!(impressions_count: 25)
        end

        get :browse, params: { sort_by: 'popularity_desc' }
        expect(assigns(:sort_by)).to eq('popularity')
        expect(assigns(:collections).map(&:id)).to eq([volume_1.id, periodical.id, volume_series.id, volume_2.id])
      end

      it 'sorts by publication date when requested' do
        Chewy.strategy(:atomic) do
          volume_1.update!(normalized_pub_year: 2000)
          volume_2.update!(normalized_pub_year: 1990)
          periodical.update!(normalized_pub_year: 1980)
          volume_series.update!(normalized_pub_year: 2010)
        end

        get :browse, params: { sort_by: 'publication_date_asc' }
        expect(assigns(:sort_by)).to eq('publication_date')
        expect(assigns(:collections).map(&:id)).to eq([periodical.id, volume_2.id, volume_1.id, volume_series.id])
      end
    end

    context 'with invalid query' do
      it 'returns bad request for invalid to_letter parameter' do
        get :browse, params: { to_letter: 'invalid' }
        expect(response).to have_http_status(:bad_request)
      end
    end

    context 'with combined filters' do
      it 'applies multiple filters together' do
        get :browse, params: { ckb_collection_types: ['volume'], search_input: 'Alpha' }
        expect(response).to be_successful
        expect(assigns(:collections).map(&:id)).to contain_exactly(volume_1.id)
      end
    end
  end

  describe '#remove_cover_image' do
    include_context 'when editor logged in'

    let(:collection_with_cover) do
      create(:collection).tap do |c|
        c.cover_image.attach(io: StringIO.new(Rails.root.join('spec/fixtures/files/test_image.jpg').binread),
                             filename: 'cover.jpg', content_type: 'image/jpeg')
      end
    end

    it 'purges the cover image and redirects back' do
      post :remove_cover_image, params: { collection_id: collection_with_cover.id }
      expect(collection_with_cover.reload.cover_image).not_to be_attached
      expect(response).to redirect_to(collection_manage_path(collection_with_cover))
    end

    it 'is a no-op when no cover image is attached' do
      collection = create(:collection)
      post :remove_cover_image, params: { collection_id: collection.id }
      expect(response).to redirect_to(collection_manage_path(collection))
    end
  end

  describe '#remove_back_cover_image' do
    include_context 'when editor logged in'

    let(:collection_with_back_cover) do
      create(:collection).tap do |c|
        c.back_cover_image.attach(io: StringIO.new(Rails.root.join('spec/fixtures/files/test_image.jpg').binread),
                                  filename: 'back.jpg', content_type: 'image/jpeg')
      end
    end

    it 'purges the back cover image, leaving the front cover alone, and redirects back' do
      collection_with_back_cover.cover_image.attach(
        io: StringIO.new(Rails.root.join('spec/fixtures/files/test_image.jpg').binread),
        filename: 'cover.jpg', content_type: 'image/jpeg'
      )
      post :remove_back_cover_image, params: { collection_id: collection_with_back_cover.id }
      collection_with_back_cover.reload
      expect(collection_with_back_cover.back_cover_image).not_to be_attached
      expect(collection_with_back_cover.cover_image).to be_attached
      expect(response).to redirect_to(collection_manage_path(collection_with_back_cover))
    end

    it 'is a no-op when no back cover image is attached' do
      collection = create(:collection)
      post :remove_back_cover_image, params: { collection_id: collection.id }
      expect(response).to redirect_to(collection_manage_path(collection))
    end
  end

  describe 'cover image and cover_text' do
    let(:editor_user) { create(:user, :edit_catalog) }

    before { allow(controller).to receive(:current_user).and_return(editor_user) }

    describe '#show' do
      context 'when cover_image is attached' do
        let(:collection_with_cover) do
          create(:collection, collection_type: 'volume', manifestations: create_list(:manifestation, 2)).tap do |c|
            c.cover_image.attach(io: StringIO.new(Rails.root.join('spec/fixtures/files/test_image.jpg').binread),
                                 filename: 'cover.jpg', content_type: 'image/jpeg')
          end
        end

        it 'renders the cover image before collection items' do
          get :show, params: { id: collection_with_cover.id }
          expect(response).to be_successful
          expect(response.body).to have_css('.collection-cover-image-card')
          expect(response.body).to have_css('img.collection-cover-image')
        end
      end

      context 'when cover_image is attached and cover_text is present' do
        let(:collection_with_cover_text) do
          create(:collection, collection_type: 'volume', cover_text: '**Bold intro text**',
                              manifestations: create_list(:manifestation, 2)).tap do |c|
            c.cover_image.attach(io: StringIO.new(Rails.root.join('spec/fixtures/files/test_image.jpg').binread),
                                 filename: 'cover.jpg', content_type: 'image/jpeg')
          end
        end

        it 'renders cover_text as HTML below the cover image' do
          get :show, params: { id: collection_with_cover_text.id }
          expect(response).to be_successful
          expect(response.body).to include('<strong>Bold intro text</strong>')
          expect(response.body).to have_css('.collection-cover-text')
        end
      end

      context 'when back_cover_image is attached' do
        let(:collection_with_back_cover) do
          create(:collection, collection_type: 'volume', credits: 'A volunteer',
                              manifestations: create_list(:manifestation, 2)).tap do |c|
            c.back_cover_image.attach(io: StringIO.new(Rails.root.join('spec/fixtures/files/test_image.jpg').binread),
                                      filename: 'back.jpg', content_type: 'image/jpeg')
          end
        end

        it 'renders the back cover image after the texts and before the volunteer credits card' do
          get :show, params: { id: collection_with_back_cover.id }
          expect(response).to be_successful
          doc = Nokogiri::HTML(response.body)
          back_card = doc.at_css('.collection-back-cover-image-card')
          expect(back_card).to be_present
          expect(back_card.at_css('img.collection-back-cover-image')).to be_present
          following = back_card.xpath('following-sibling::*')
          expect(following.size).to eq(1)
          expect(following.first.text).to include('A volunteer')
          expect(back_card.xpath('preceding-sibling::*').css('.proofable')).not_to be_empty
        end
      end

      context 'when back_cover_image is not attached' do
        let(:plain_collection) do
          create(:collection, collection_type: 'volume', manifestations: create_list(:manifestation, 2))
        end

        it 'does not render a back cover card' do
          get :show, params: { id: plain_collection.id }
          expect(response).to be_successful
          expect(response.body).not_to have_css('.collection-back-cover-image-card')
        end
      end

      context 'when collection is periodical' do
        let(:issue_with_cover) do
          create(:collection, collection_type: 'periodical_issue').tap do |c|
            c.cover_image.attach(io: StringIO.new(Rails.root.join('spec/fixtures/files/test_image.jpg').binread),
                                 filename: 'issue_cover.jpg', content_type: 'image/jpeg')
          end
        end
        let(:issue_without_cover) { create(:collection, collection_type: 'periodical_issue') }
        let(:periodical) do
          create(:collection, collection_type: 'periodical',
                              included_collections: [issue_with_cover, issue_without_cover])
        end

        it 'renders the issue gallery for all issues' do
          get :show, params: { id: periodical.id }
          expect(response).to be_successful
          expect(response.body).to have_css('.periodical-issue-gallery')
          expect(response.body).to have_css('.issue-gallery-item', count: 2)
        end

        it 'uses placeholder image for issues without a cover' do
          get :show, params: { id: periodical.id }
          expect(response.body).to match(/cover_placeholder.*\.svg/)
        end
      end

      context 'when collection is periodical with no issues' do
        let(:periodical) { create(:collection, collection_type: 'periodical') }

        it 'still renders the gallery' do
          get :show, params: { id: periodical.id }
          expect(response).to be_successful
          expect(response.body).to have_css('.periodical-issue-gallery')
        end
      end
    end

    describe '#update' do
      it 'permits cover_text parameter' do
        put :update, params: { id: collection.id, collection: { cover_text: 'Some cover text' } }
        expect(collection.reload.cover_text).to eq('Some cover text')
      end

      it 'permits cover_image parameter' do
        image_file = fixture_file_upload(Rails.root.join('spec/fixtures/files/test_image.jpg'), 'image/jpeg')
        put :update, params: { id: collection.id, collection: { cover_image: image_file } }
        expect(collection.reload.cover_image).to be_attached
      end

      it 'permits back_cover_image parameter' do
        image_file = fixture_file_upload(Rails.root.join('spec/fixtures/files/test_image.jpg'), 'image/jpeg')
        put :update, params: { id: collection.id, collection: { back_cover_image: image_file } }
        expect(collection.reload.back_cover_image).to be_attached
        expect(collection.cover_image).not_to be_attached
      end
    end
  end
end
