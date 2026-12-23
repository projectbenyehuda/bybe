# frozen_string_literal: true

require 'rails_helper'

# GH #48: /works and /authors remember the filters and sort order last applied by each user / visitor
RSpec.describe 'Remembered browse filters', type: :request do
  let!(:prose) { create(:manifestation, title: 'Some Prose', genre: :prose) }
  let!(:poem) { create(:manifestation, title: 'Some Poem', genre: :poetry) }

  before do
    start_new_session
    import_and_await(ManifestationsIndex, [prose, poem])
    import_and_await(AuthoritiesIndex, Authority.all.to_a)
  end

  after do
    Chewy.massacre
  end

  def start_new_session
    reset!
    host! 'localhost:3000' # the host used by *_url helpers, so that referrers are same-origin
  end

  # Submit the filter forms the way the browse pages do: by an ordinary page load
  def apply_works_filters(filters, referer: works_url)
    get works_path, params: filters, headers: { 'Referer' => referer }
    expect(response).to be_successful
  end

  def apply_authors_filters(filters)
    post authors_path, params: filters, headers: { 'Referer' => authors_url }
    expect(response).to be_successful
  end

  shared_examples 'remembers filters' do
    it 'restores last-used works filters' do
      apply_works_filters({ ckb_genres: ['poetry'] })
      apply_works_filters({ ckb_genres: ['prose'], sort_by: 'popularity_desc', page: '1', date_type: 'created' })

      get works_path
      expect(response).to redirect_to(
        works_path(ckb_genres: ['prose'], date_type: 'created', sort_by: 'popularity_desc')
      )

      follow_redirect!
      expect(rendered).to have_css('#genre_prose[checked]')
      expect(rendered).to have_css('#browse_mainlist li', text: 'Some Prose')
      expect(rendered).to have_no_css('#browse_mainlist li', text: 'Some Poem')
    end

    it 'restores last-used authors filters, independently of works filters' do
      apply_authors_filters({ ckb_genders: ['female'] })

      get works_path
      expect(response).to be_successful

      get authors_path
      expect(response).to redirect_to(authors_path(ckb_genders: ['female']))

      follow_redirect!
      expect(rendered).to have_css('#gender_female[checked]')
    end
  end

  context 'when visitor is anonymous' do
    it_behaves_like 'remembers filters'

    it 'does not share filters with other visitors' do
      apply_works_filters({ ckb_genres: ['prose'] })
      start_new_session

      get works_path
      expect(response).to be_successful
    end
  end

  context 'when user is logged in' do
    let(:user) { create(:user) }

    before { login_as(user) }

    it_behaves_like 'remembers filters'

    it 'keeps filters across sessions' do
      apply_works_filters({ ckb_genres: ['prose'] })
      start_new_session
      apply_authors_filters({ ckb_genders: ['female'] }) # the stubbed login doesn't start a session, but this does

      get works_path
      expect(response).to redirect_to(works_path(ckb_genres: ['prose']))
    end
  end

  it 'restores filters in /works/all, where the navigation menu links to' do
    apply_works_filters({ ckb_genres: ['prose'] })

    get all_works_path
    expect(response).to redirect_to(works_path(ckb_genres: ['prose']))
  end

  it 'prefers explicit params over remembered filters, without replacing them' do
    apply_works_filters({ ckb_genres: ['prose'] })

    get works_path, params: { ckb_genres: ['poetry'] }
    expect(response).to be_successful
    expect(rendered).to have_css('#genre_poetry[checked]')
    expect(rendered).to have_no_css('#genre_prose[checked]')

    get works_path
    expect(response).to redirect_to(works_path(ckb_genres: ['prose']))
  end

  it 'remembers filters submitted by XHR' do
    get works_path, params: { ckb_genres: ['prose'] }, xhr: true

    get works_path
    expect(response).to redirect_to(works_path(ckb_genres: ['prose']))
  end

  it 'remembers filters submitted from the works by tag page' do
    apply_works_filters({ ckb_genres: ['prose'] }, referer: search_by_tag_url(create(:tag).id))

    get works_path
    expect(response).to redirect_to(works_path(ckb_genres: ['prose']))
  end

  it 'does not remember filters of links from other pages or sites' do
    [periodicals_index_url, manifestation_url(prose), 'http://localhost:3000/nosuchpage',
     'https://example.org/works', 'not a url'].each do |referer|
      apply_works_filters({ ckb_genres: ['prose'] }, referer: referer)

      get works_path
      expect(response).to be_successful, "filters were remembered for referrer #{referer}"
    end
  end

  it 'does not apply remembered filters to works by tag' do
    apply_works_filters({ ckb_genres: ['prose'] })

    get search_by_tag_path(create(:tag).id)
    expect(response).to be_successful
  end

  it 'forgets filters once they are reset' do
    apply_works_filters({ ckb_genres: ['prose'] })
    apply_works_filters({ search_input: '', date_type: 'created', search_type: 'authorname' })

    get works_path
    expect(response).to be_successful
  end

  it 'remembers sort order without any filters, until the default one is chosen' do
    apply_works_filters({ sort_by: 'popularity_desc', date_type: 'created' })
    apply_authors_filters({ sort_by: 'birth_date_desc' })

    get works_path
    expect(response).to redirect_to(works_path(sort_by: 'popularity_desc'))
    get authors_path
    expect(response).to redirect_to(authors_path(sort_by: 'birth_date_desc'))

    apply_works_filters({ sort_by: 'alphabetical_asc' })
    get works_path
    expect(response).to be_successful
  end

  it 'remembers filter sets longer than 255 characters' do
    filters = { ckb_genres: ['prose'], fulltext_input: 'שלום ' * 60 }
    apply_works_filters(filters)

    get works_path
    expect(response).to redirect_to(works_path(filters))
  end

  it 'does not remember filter sets too long to be redirected to' do
    apply_authors_filters({ ckb_genders: ['female'] })
    apply_authors_filters({ search_input: 'a' * 3001 })

    get authors_path
    expect(response).to be_successful
  end

  it 'does not create a BaseUser when there is nothing to remember' do
    expect { apply_works_filters({ sort_by: 'alphabetical_asc' }) }.not_to change(BaseUser, :count)
  end
end
