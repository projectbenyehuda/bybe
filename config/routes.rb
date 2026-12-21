# frozen_string_literal: true

include BybeUtils

Bybeconv::Application.routes.draw do
  get 'periodicals', to: 'periodicals#index', as: 'periodicals_index'
  get 'periodicals/show'
  get 'pby_volumes', to: 'collections#pby_volumes', as: 'pby_volumes'
  get 'collections_migration/index'
  get 'collections_migration/person'
  post 'collections_migration/migrate'
  post 'collections_migration/create_collection'

  # Special route for user-friendly file links to be used in Manifestation and StaticPage markdown
  get 'files/:record_type/:record_id/*filename', to: 'files#download', as: 'file_download', format: false

  namespace :admin do
    # Mass update tool
    get  'mass_update' => 'mass_updates#new', as: 'mass_update'
    post 'mass_update' => 'mass_updates#create'
    get  'mass_update/collection_contents' => 'mass_updates#collection_contents',
         as: 'mass_update_collection_contents'
    get  'mass_update/authority_manifestations' => 'mass_updates#authority_manifestations',
         as: 'mass_update_authority_manifestations'
    get  'mass_update/authority_volumes' => 'mass_updates#authority_volumes',
         as: 'mass_update_authority_volumes'
    get  'mass_update/record_info' => 'mass_updates#record_info',
         as: 'mass_update_record_info'
    resources :saved_selections, only: %i(index show create destroy)

    resources :featured_contents do
      resources :features, controller: 'featured_content_features', only: %i(create)
    end
    resources :featured_content_features, only: %i(destroy)

    resources :featured_authors do
      resources :features, controller: 'featured_author_features', only: %i(create)
    end
    resources :featured_author_features, only: %i(destroy)

    resources :projects

    resources :authorities, only: [] do
      member do
        post :refresh_uncollected_works_collection
      end
    end

    # Tags and Taggings management
    resources :tags do
      member do
        post :add_alias
        post :make_primary_alias
        delete :remove_alias
      end
    end
    resources :taggings, only: %i(index show destroy)
  end

  namespace :lexicon, path: :lex do # use path 'lex' to avoid conflict with old Lexicon hosted on benyehuda.org/lexicon
    root to: 'entries#list' # default to main public view

    # Public list of published entries
    match 'list', to: 'entries#list', as: :entries_list, via: %i(get post)
    match 'admin', to: 'entries#index', as: :lex_backend, via: %i(get post)

    resources :people, only: %i(edit update new create) do
      # Sub-headings of the general citations (ספרים, מאמרים, ...) -- see LexCitationGroup
      resources :citation_groups, shallow: true, only: %i(create update destroy) do
        post :reorder, on: :member
      end
      resources :citations, shallow: true, except: %i(show) do
        post :reorder, on: :member
        resources :authors, controller: 'citation_authors', only: %i(index create)
        member do
          get :text_links
          post :add_text_link
          delete :remove_text_link
          patch :use_archive
        end
      end
      # Sub-headings within the work-type sections of the works list -- see LexPersonWorkGroup
      resources :work_groups, shallow: true, only: %i(create update destroy) do
        post :reorder, on: :member
      end
      resources :works, controller: 'person_works', shallow: true, except: %i(show) do
        post :reorder, on: :member
        resources :linked_people, only: %i(index create)
        member do
          get :title_links
          post :add_title_link
          delete :remove_title_link
          get :comment_links
          post :add_comment_link
          delete :remove_comment_link
        end
      end
    end

    resources :citation_authors, only: %i(update destroy) do
      member do
        get :match
        # Pointing a plaintext author at an arbitrary URL, as opposed to matching it to an entry
        get :edit_link
        patch :update_link
      end
    end
    resources :linked_people, only: %i(destroy) do
      member do
        post :reorder
      end
    end

    resources :publications, only: %i(edit update new create)
    resources :entries, except: %i(new create) do
      collection do
        get :autocomplete
      end
      member do
        patch :unlock
      end
      resources :attachments, only: %i(index create destroy)
      resources :links, shallow: true, except: %i(show) do
        patch :use_archive, on: :member
      end
      # Authority control identifiers: a single JSON column on the entry, hence a singular resource
      resource :external_identifiers, only: %i(show update)
    end

    # Verification workbench
    get 'verification/queue', to: 'verification#index', as: :verification_queue
    get 'verification', to: 'verification#index', as: :verification_index
    scope :verification do
      get ':id', to: 'verification#show', as: :verification
      get ':id/source', to: 'verification#source', as: :verification_source
      patch ':id/unlock', to: 'verification#unlock', as: :unlock_verification
      patch ':id/update_checklist', to: 'verification#update_checklist', as: :update_checklist_verification
      patch ':id/save_progress', to: 'verification#save_progress', as: :save_progress_verification
      patch ':id/set_profile_image', to: 'verification#set_profile_image', as: :set_profile_image_verification
      delete ':id/clear_profile_image', to: 'verification#clear_profile_image',
                                        as: :clear_profile_image_verification
      delete ':id/remove_attachment', to: 'verification#remove_attachment', as: :remove_attachment_verification
      patch ':id/confirm_work_match', to: 'verification#confirm_work_match', as: :confirm_work_match_verification
      patch ':id/confirm_citation_subject', to: 'verification#confirm_citation_subject',
                                            as: :confirm_citation_subject_verification
      post ':id/mark_verified', to: 'verification#mark_verified', as: :mark_verified_verification
      get ':id/bio_comparison', to: 'verification#bio_comparison', as: :bio_comparison_verification
      get ':id/escalate_form', to: 'verification#escalate_form', as: :escalate_form_verification
      post ':id/escalate', to: 'verification#escalate', as: :escalate_verification
      get ':id/edit_section', to: 'verification#edit_section', as: :edit_section_verification
      patch ':id/update_section', to: 'verification#update_section', as: :update_section_verification
      post ':id/report_to_monday', to: 'verification#report_to_monday', as: :report_to_monday_verification
    end

    resources :files, only: :index do
      member do
        post :migrate
        post :redo_migration
      end
    end

    # handling for legacy links support
    get '*old_path', to: 'legacy_links#open_legacy_link',
                     format: false # otherwise :old_path param will not contain file extension
  end

  resources :lex_links

  resources :ingestibles do
    resources :authorities, controller: :ingestible_authorities, only: %i(create destroy) do
      member do
        post :replace
      end
    end
    resources :collection_authorities, controller: :ingestible_collection_authorities, only: %i(create destroy) do
      member do
        post :replace
      end
    end
    resources :texts, controller: :ingestible_texts, only: %i(edit update) do
      member do
        post :save_to_cache
        get :fetch_cached_version
      end
    end
    collection do
      get :autocomplete_authority_full
      get :autocomplete_collection_full
      get 'collection_descendants/:id', action: :collection_descendants, as: :collection_descendants
    end
    member do
      get :review
      patch :update_markdown
      patch :update_toc
      post :update_toc_list
      get :edit_toc
      post :ingest
      post :undo
      patch :unlock
      delete :purge_docx
    end
  end

  resources :collection_items, only: %i(create edit update destroy) do
    member do
      post :drag_item
      post :transplant_item
    end
  end

  resources :collections, only: %i(show create update destroy) do
    get 'manage'
    get 'readmode'
    post 'download'
    get 'print'
    get 'kwic'
    get 'kwic_download'
    get 'kwic_context/:manifestation_id/:paragraph', action: :kwic_context, as: :kwic_context
    get 'periodical_issues'
    post 'add_periodical_issue'
    post 'add_external_link'
    post 'remove_external_link'
    post 'remove_cover_image'
    post 'remove_back_cover_image'
  end

  # Not inside resources block because it doesn't require a collection_id (creates new periodical)
  post 'collections/create_periodical_with_issue' => 'collections#create_periodical_with_issue',
       as: 'create_periodical_with_issue'

  # External link proposal (works for any linkable type)
  post 'external_links/propose' => 'external_links#propose', as: 'propose_external_link'
  delete 'external_links/:id' => 'external_links#destroy', as: 'external_link'

  # External link moderation
  get 'external_links/moderate' => 'external_links#moderate', as: 'moderate_external_links'
  post 'external_links/:id/approve' => 'external_links#approve', as: 'approve_external_link'
  post 'external_links/:id/reject' => 'external_links#reject', as: 'reject_external_link'
  post 'external_links/:id/escalate' => 'external_links#escalate', as: 'escalate_external_link'

  get 'autocomplete_publication_title' => 'admin#autocomplete_publication_title', as: 'autocomplete_publication_title'
  get 'autocomplete_collection_title' => 'admin#autocomplete_collection_title', as: 'autocomplete_collection_title'
  get 'autocomplete_authority_name_and_aliases' => 'admin#autocomplete_authority_name_and_aliases',
      as: 'autocomplete_authority_name_and_aliases'
  match 'author/:id/manage_toc' => 'authors#manage_toc', as: 'authors_manage_toc', via: %i(get post)

  resources :involved_authorities, only: %i(index create destroy)

  resources :user_blocks
  resource :user_preferences, only: %i(edit update)
  get 'crowd/index'
  get 'crowd/populate_edition' => 'crowd#populate_edition', as: 'crowd_populate_edition'
  get 'crowd/populate_edition/:id' => 'crowd#populate_edition', as: 'crowd_populate_edition_id'
  post 'crowd/do_populate_edition' => 'crowd#do_populate_edition', as: 'crowd_do_populate_edition'

  mount Rswag::Ui::Engine => '/api-docs'
  mount Rswag::Api::Engine => '/api-docs'
  mount V1::Api => '/'

  resources :anthology_texts do
    post 'mass_create', on: :collection
    get 'confirm_destroy'
  end

  get 'anthologies/browse', to: 'anthologies#browse', as: 'anthologies_browse'
  resources :anthologies
  match 'anthologies/print/:id' => 'anthologies#print', as: 'anthology_print', via: %i(get post)
  match 'anthologies/download/:id' => 'anthologies#download', as: 'anthology_download', via: %i(get post)
  match 'anthologies/seq/:id' => 'anthologies#seq', as: 'anthology_seq', via: %i(get post)
  get 'anthologies/clone/:id' => 'anthologies#clone', as: 'anthology_clone'
  resources :news_items
  resources :bib_sources
  resources :holdings
  resources :publications
  get 'bib/index'
  get 'bib/scans' => 'bib#scans', as: 'bib_scans'
  get 'bib/authority/:authority_id' => 'bib#authority', as: 'bib_authority'
  match 'bib/pubs_by_authority', via: %i(get post)
  get 'bib/pubs_maybe_done'
  get 'bib/publication_mark_false_positive/:id' => 'bib#publication_mark_false_positive',
      as: 'publication_mark_false_positive'
  get 'bib/make_scanning_task/:id' => 'bib#make_scanning_task', as: 'bib_make_scanning_task'
  get 'bib/todo_by_location'
  get 'bib/holding_status/:id' => 'bib#holding_status', as: 'holding_status'
  post 'bib/make_author_page'
  match 'bib/shopping/:source_id' => 'bib#shopping', as: 'bib_shopping', via: %i(get post)

  get 'aboutnesses/remove'

  get 'static_pages/render'

  get 'admin/index'
  get 'admin/missing_languages'
  get 'admin/missing_genres'
  get 'admin/missing_copyright'
  get 'admin/missing_images'
  get 'admin/messy_tocs'
  get 'admin/tocs_missing_links'
  match 'admin/authors_without_works', via: %i(get post)
  get 'admin/incongruous_copyright'
  get 'admin/suspicious_headings'
  get 'admin/suspected_typos'
  get 'admin/texts_between_dates'
  get 'admin/authority_records_between_dates'
  get 'admin/first_manifestations_between_dates'
  get 'admin/downloads_by_format'
  get 'admin/suspicious_titles'
  get 'admin/slash_in_titles'
  get 'admin/similar_titles'
  get 'admin/periodless'
  get 'admin/suspicious_translations'
  get 'admin/duplicate_works'
  get 'admin/suspicious_intellectual_property'
  get 'admin/doubly_contained_works'
  get 'admin/recent_manifestation_changes' => 'admin#recent_manifestation_changes',
      as: 'admin_recent_manifestation_changes'
  post 'admin/update_authority_intellectual_property/:id' => 'admin#update_authority_intellectual_property',
       as: 'update_authority_intellectual_property'
  post 'admin/merge_works' => 'admin#merge_works', as: 'merge_works'
  get 'admin/mark_similar_as_valid/:id' => 'admin#mark_similar_as_valid', as: 'mark_similar_as_valid'
  get 'admin/mark_slash_title_as_okay/:item_type/:id' => 'admin#mark_slash_title_as_okay',
      as: 'mark_slash_title_as_okay'
  get 'admin/mark_typos_as_okay/:id' => 'admin#mark_typos_as_okay', as: 'mark_typos_as_okay'
  get 'admin/translated_from_multiple_languages'
  get 'admin/raw_tocs'
  get 'admin/my_convs/:id' => 'admin#my_convs', as: 'my_convs'
  get 'admin/tag_moderation' => 'admin#tag_moderation', as: 'tag_moderation'
  get 'admin/tag_review/:id' => 'admin#tag_review', as: 'tag_review'
  get 'admin/tagging_review/:id' => 'admin#tagging_review', as: 'tagging_review'
  post 'admin/approve_tag/:id' => 'admin#approve_tag', as: 'approve_tag'
  post 'admin/approve_tag_and_next/:id' => 'admin#approve_tag_and_next', as: 'approve_tag_and_next'
  post 'admin/reject_tag/:id' => 'admin#reject_tag', as: 'reject_tag'
  post 'admin/reject_tag_and_next/:id' => 'admin#reject_tag_and_next', as: 'reject_tag_and_next'
  post 'admin/undo_reject_tag/:id' => 'admin#undo_reject_tag', as: 'undo_reject_tag'
  post 'admin/approve_tagging/:id' => 'admin#approve_tagging', as: 'approve_tagging'
  post 'admin/reject_tagging/:id' => 'admin#reject_tagging', as: 'reject_tagging'
  post 'admin/undo_approve_tagging/:id' => 'admin#undo_approve_tagging', as: 'undo_approve_tagging'
  post 'admin/undo_reject_tagging/:id' => 'admin#undo_reject_tagging', as: 'undo_reject_tagging'
  post 'admin/escalate_tag/:id' => 'admin#escalate_tag', as: 'escalate_tag'
  post 'admin/escalate_tagging/:id' => 'admin#escalate_tagging', as: 'escalate_tagging'
  get 'admin/merge_tag/:id' => 'admin#merge_tag', as: 'merge_tag'
  post 'admin/merge_tag' => 'admin#do_merge_tag', as: 'do_merge_tag'
  get 'admin/edit_tag/:id' => 'admin#edit_tag', as: 'edit_tag'
  post 'admin/update_tag/:id' => 'admin#update_tag', as: 'update_tag'
  post 'admin/add_tag_name/:id' => 'admin#add_tag_name', as: 'add_tag_name'
  delete 'admin/remove_tag_name/:id' => 'admin#remove_tag_name', as: 'remove_tag_name'
  get 'admin/merge_tagging/:id' => 'admin#merge_tagging', as: 'merge_tagging'
  post 'admin/merge_tagging' => 'admin#do_merge_tagging', as: 'do_merge_tagging'
  post 'admin/warn_user/:id' => 'admin#warn_user', as: 'warn_user'
  post 'admin/block_user/:id' => 'admin#block_user', as: 'block_user'
  post 'admin/unblock_user/:id' => 'admin#unblock_user', as: 'unblock_user'
  get 'admin/conversion_verification'
  get 'admin/assign_conversion_verification' => 'admin#assign_conversion_verification',
      as: 'assign_conversion_verification'
  get 'admin/assign_proofs' => 'admin#assign_proofs', as: 'assign_proofs'
  get 'admin/static_pages_list'
  get 'admin/static_page/new' => 'admin#static_page_new', as: 'static_page_new'
  post 'admin/static_page/create' => 'admin#static_page_create', as: 'static_page_create'
  get 'admin/static_page/edit/:id' => 'admin#static_page_edit', as: 'static_page_edit'
  patch 'admin/static_page/update' => 'admin#static_page_update', as: 'static_page_update'
  get 'admin/static_page/:id' => 'admin#static_page_show', as: 'static_page_show'
  get 'admin/volunteer_profiles_list'
  get 'admin/confirm_with_comment' => 'admin#confirm_with_comment', as: 'confirm_with_comment'
  get 'admin/volunteer_profile/new' => 'admin#volunteer_profile_new', as: 'volunteer_profile_new'
  post 'admin/volunteer_profile/create' => 'admin#volunteer_profile_create', as: 'volunteer_profile_create'
  get 'admin/volunteer_profile/edit/:id' => 'admin#volunteer_profile_edit', as: 'volunteer_profile_edit'
  patch 'admin/volunteer_profile/update' => 'admin#volunteer_profile_update', as: 'volunteer_profile_update'
  post 'admin/volunteer_profile/add_feature' => 'admin#volunteer_profile_add_feature',
       as: 'volunteer_profile_add_feature'
  get 'admin/volunteer_profile/delete_feature/:id' => 'admin#volunteer_profile_delete_feature',
      as: 'volunteer_profile_delete_feature'
  get 'admin/volunteer_profile/:id' => 'admin#volunteer_profile_show', as: 'volunteer_profile_show'
  get 'admin/volunteer_profile/destroy/:id' => 'admin#volunteer_profile_destroy', as: 'volunteer_profile_destroy'
  get 'autocomplete_manifestation_title' => 'admin#autocomplete_manifestation_title',
      as: 'autocomplete_manifestation_title'
  get 'autocomplete_person_name' => 'admin#autocomplete_person_name', as: 'autocomplete_person_name'

  get 'autocomplete_tag_name' => 'application#autocomplete_tag_name_name', as: 'autocomplete_tag_name'
  get 'autocomplete_dict_entry' => 'manifestation#autocomplete_dict_entry', as: 'autocomplete_dict_entry'
  get 'admin/sitenotice_list'
  get 'admin/sitenotice/new' => 'admin#sitenotice_new', as: 'sitenotice_new'
  post 'admin/sitenotice/create' => 'admin#sitenotice_create', as: 'sitenotice_create'
  get 'admin/sitenotice/edit/:id' => 'admin#sitenotice_edit', as: 'sitenotice_edit'
  patch 'admin/sitenotice/update' => 'admin#sitenotice_update', as: 'sitenotice_update'
  get 'admin/sitenotice/destroy/:id' => 'admin#sitenotice_destroy', as: 'sitenotice_destroy'
  get 'admin/sitenotice/:id' => 'admin#sitenotice_show', as: 'sitenotice_show'
  get 'volunteer/:id' => 'user#show', as: 'volunteer_show'

  get '/mobile_search' => 'application#mobile_search'
  match 'search/results', via: %i(get post), as: 'search_results_internal'
  get 'authors/all', as: 'all_authors'
  get 'authors/genre'
  get 'authors/show'
  get 'authors/new', as: 'authors_new'
  get 'authors/edit'
  match 'authors/list', via: %i(get post)
  get 'authors/print'
  post 'authors/update'
  get 'authors/destroy', as: 'authors_destroy'
  post 'authors/create'
  patch 'authors/update'
  get 'authors/get_random_author'
  get 'authors/volumes', as: 'authority_volumes'
  post 'authors/add_link/:id' => 'authors#add_link', as: 'author_add_link'
  post 'authors/delete_link/:id' => 'authors#delete_link', as: 'author_delete_link'
  get 'authors/edit_link/:id' => 'authors#edit_link', as: 'author_edit_link'
  patch 'authors/update_link/:id' => 'authors#update_link', as: 'author_update_link'
  match 'author/:id/edit_toc' => 'authors#edit_toc', as: 'authors_edit_toc', via: %i(get post)
  match 'author/:id/to_manual_toc' => 'authors#to_manual_toc', as: 'authors_to_manual_toc', via: %i(get post)
  match 'author/:id' => 'authors#toc', as: 'authority', via: %i(get post)

  match 'author/publish/:id' => 'authors#publish', as: 'author_publish', via: %i(get post)
  get 'author/:id/delete_photo' => 'authors#delete_photo', as: 'delete_author_photo'
  get 'author/:id/whatsnew' => 'authors#whatsnew_popup', as: 'author_whatsnew_popup'
  get 'author/:id/links' => 'authors#all_links', as: 'author_links_popup'
  get 'welcome/:id/featured_popup' => 'welcome#featured_popup', as: 'featured_content_popup'
  get 'welcome/:id/featured_author' => 'welcome#featured_author_popup', as: 'featured_author_popup'
  get 'author/:id/latest' => 'authors#latest_popup', as: 'author_latest_popup'
  get 'author/:id/kwic' => 'authors#kwic', as: 'author_kwic'
  get 'author/:id/kwic/download' => 'authors#kwic_download', as: 'author_kwic_download'
  get 'author/:id/kwic/context/:manifestation_id/:paragraph' => 'authors#kwic_context', as: 'author_kwic_context'
  get 'add_tagging/:taggable_type/:taggable_id' => 'taggings#add_tagging_popup', as: 'add_tagging_popup'
  get 'pending_taggings/:tag_id' => 'taggings#pending_taggings_popup', as: 'pending_taggings_popup'
  get '/page/:tag' => 'static_pages#view', as: 'static_pages_by_tag', via: [:get]
  get 'read/:id' => 'manifestation#read', as: 'manifestation'
  match 'dict/:id' => 'manifestation#dict', as: 'dict_browse', via: %i(get post)
  get 'dict/:id/print' => 'manifestation#dict_print', as: 'dict_print'
  get 'dict/:id/:entry' => 'manifestation#dict_entry', as: 'dict_entry'
  get 'dict/:id/:entry/print' => 'manifestation#dict_entry_print', as: 'dict_entry_print'
  get 'read/:id/read' => 'manifestation#readmode', as: 'manifestation_readmode'
  get 'periods' => 'manifestation#periods', as: 'periods'
  match 'authors', to: 'authors#browse', as: 'authors', via: %i(get post)
  get 'works', to: 'manifestation#browse', as: 'works'
  get 'works/all', to: 'manifestation#all', as: 'all_works'
  match 'collections', to: 'collections#browse', as: 'collections_browse', via: %i(get post)
  match 'manifestation/genre' => 'manifestation#genre', as: 'genre', via: %i(get post)
  match 'period/:period' => 'manifestation#period', as: 'period', via: %i(get post)
  match 'translations' => 'manifestation#translations', as: 'translations', via: %i(get post)
  get 'whatsnew' => 'manifestation#whatsnew', as: 'whatsnew'
  match 'tag/:id/works' => 'manifestation#by_tag', as: 'search_by_tag', via: %i(get post)
  match 'tag/:id/authors' => 'authors#by_tag', as: 'authors_by_tag', via: %i(get post)
  get 'tag/:id' => 'taggings#tag_portal', as: 'tag'
  post 'tag_by_name' => 'taggings#tag_by_name', as: 'tag_by_name'
  match 'download/:id' => 'manifestation#download', as: 'manifestation_download', via: %i(get post)
  match 'print/:id' => 'manifestation#print', as: 'manifestation_print', via: %i(get post)
  get 'kwic/:id' => 'manifestation#kwic', as: 'manifestation_kwic'
  get 'kwic/:id/download' => 'manifestation#kwic_download', as: 'manifestation_kwic_download'
  get 'kwic/:id/context/:paragraph' => 'manifestation#kwic_context', as: 'manifestation_kwic_context'
  get 'manifestation/show/:id' => 'manifestation#show', as: 'manifestation_show'
  get 'manifestation/snippets' => 'manifestation#snippets', as: 'manifestation_snippets'
  get 'manifestation/render_html'
  get 'manifestation/chomp_period/:id' => 'manifestation#chomp_period', as: 'manifestation_chomp_period'
  post 'manifestation/set_bookmark'
  post 'manifestation/remove_bookmark'
  get 'manifestation/fetch_originating_task/:id' => 'manifestation#fetch_originating_task',
      as: 'manifestation_fetch_originating_task'
  get 'manifestation/edit/:id' => 'manifestation#edit', as: 'manifestation_edit'
  get 'manifestation/remove_image/:id' => 'manifestation#remove_image'
  get 'manifestation/edit_metadata/:id' => 'manifestation#edit_metadata', as: 'manifestation_edit_metadata'
  get 'manifestation/preview_link_expression/:id' => 'manifestation#preview_link_expression',
      as: 'manifestation_preview_link_expression'
  post 'manifestation/link_expression/:id' => 'manifestation#link_expression',
       as: 'manifestation_link_expression'
  post 'manifestation/soft_delete/:id' => 'manifestation#soft_delete', as: 'manifestation_soft_delete'
  post 'manifestation/convert_to_collection/:id' => 'manifestation#convert_to_collection',
       as: 'manifestation_convert_to_collection'
  post 'manifestation/undo_soft_delete/:id' => 'manifestation#undo_soft_delete',
       as: 'manifestation_undo_soft_delete'
  match 'manifestation/list', via: %i(get post)
  get 'manifestation/genre' => 'manifestation#genre', as: 'manifestation_genre'
  get 'manifestation/index', as: 'manifestation_index'
  get 'manifestation/remove_link'
  post 'manifestation/update'
  patch 'manifestation/update'
  post 'manifestation/add_images'
  get 'manifestation/get_random'
  post 'manifestation/like'
  post 'manifestation/unlike'
  get 'manifestation/surprise_work'
  get 'manifestation/autocomplete_works_by_author'
  get 'manifestation/autocomplete_authority_name' => 'manifestation#autocomplete_authority_name',
      as: 'manifestation_autocomplete_authority_name'
  get 'work/show/:id' => 'manifestation#workshow', as: 'work_show' # temporary, until we have a works controller
  get 'manifestation/add_aboutnesses/:id' => 'manifestation#add_aboutnesses'
  get 'manifestation/:id/versions' => 'manifestation#versions',
      as: 'manifestation_versions'
  get 'manifestation/:id/versions/:version_id/diff' => 'manifestation#version_diff',
      as: 'manifestation_version_diff'
  post 'manifestation/:id/versions/:version_id/restore' => 'manifestation#restore_version',
       as: 'manifestation_restore_version'
  resources :api_keys, except: :show do
    member do
      patch :toggle_status
    end
  end
  get 'taggings/render_tags', as: 'render_tags'
  get 'tag_suggest' => 'taggings#suggest', as: 'tag_suggest'
  match 'tags' => 'taggings#browse', via: %i(get post), as: 'tags_browse'
  get 'tags/listall' => 'taggings#listall_tags', as: 'tags_listall'
  resources :taggings
  resources :aboutnesses
  resources :preferences, only: [:update]

  match 'user/list', via: %i(get post)
  post 'user/set_editor_bit'
  get 'user/:id/make_editor' => 'user#make_editor', as: 'user_make_editor'
  get 'user/:id/make_crowdsourcer' => 'user#make_crowdsourcer', as: 'user_make_crowdsourcer'
  get 'user/:id/make_admin' => 'user#make_admin', as: 'user_make_admin'
  get 'user/:id/unmake_editor' => 'user#unmake_editor', as: 'user_unmake_editor'
  get 'user/:id/unmake_crowdsourcer' => 'user#unmake_crowdsourcer', as: 'user_unmake_crowdsourcer'
  get 'user/:id' => 'user#show', as: 'user_show'
  get 'welcome/index'
  get 'welcome/contact'
  get 'welcome/volunteer'
  post 'welcome/submit_contact'
  post 'welcome/submit_volunteer'
  get 'admin/manifestation_batch_tools' => 'admin#manifestation_batch_tools',
      as: 'manifestation_batch_tools_admin_index'
  delete 'admin/destroy_manifestation' => 'admin#destroy_manifestation', as: 'destroy_manifestation_admin_index'
  post 'admin/unpublish_manifestation' => 'admin#unpublish_manifestation', as: 'unpublish_manifestation_admin_index'
  if Rails.env.test?
    namespace :test do
      resource :session, only: :create
    end
  end
  get 'session/create'
  get 'session/destroy'
  get 'session/login'
  get 'session/dismiss_sitenotice'
  post 'session/do_login'

  get '/auth/:provider/callback' => 'session#create'
  post '/auth/:provider/callback' => 'session#create'

  match 'auth/failure', to: redirect('/'), via: %i(get post)
  match 'signout', to: 'session#destroy', as: 'signout', via: %i(get post)

  resources :html_dirs
  match 'html_dirs/:id/guess_author' => 'html_dirs#guess_author', via: %i(get post)
  match 'html_dirs/:id/associate_viaf' => 'html_dirs#associate_viaf', as: 'html_dirs_associate_viaf', via: %i(get post)

  resources :proofs, only: %i(index show create new) do
    member do
      post :resolve
    end
    collection do
      post :purge
    end
  end

  get 'legacy_recommendation/list'
  get 'legacy_recommendation/purge' => 'legacy_recommendation#purge', as: 'legacy_recommendation_purge'
  match 'legacy_recommendation/:id/resolve' => 'legacy_recommendation#resolve', as: 'legacy_recommendation_resolve',
        via: %i(get post)
  resources :legacy_urls
  resources :legacy_recommendations
  resources :recommendations

  get 'recommendation/display/:id' => 'recommendations#display', as: 'recommendation_display'

  get 'html_file/analyze'
  match 'html_file/:id/edit' => 'html_file#edit', as: 'html_file_edit', via: %i(get post)
  post 'html_file/:id/update' => 'html_file#update'
  match 'html_file/:id/confirm_html_dir_person' => 'html_file#confirm_html_dir_person',
        as: 'html_file_confirm_html_dir_person', via: %i(get post)
  get 'html_file/analyze_all'
  get 'html_file/:id/frbrize' => 'html_file#frbrize', as: 'html_file_frbrize'

  get 'html_file/list'
  get 'html_file/list_for_editor'
  get 'html_file/publish'
  post 'html_file/list'
  get 'html_file/publish'
  get 'html_file/parse'
  get 'html_file/render_html'
  post 'html_file/render_html'
  get 'html_file/unsplit'
  get 'html_file/chop1'
  get 'html_file/choplast1'
  get 'html_file/chop2'
  get 'html_file/choplast2'
  get 'html_file/chop3'
  get 'html_file/chop_title'
  get 'html_file/poetry'
  get 'html_file/mark_manual'
  get 'html_file/new'
  get 'html_file/mark_superseded'
  match 'html_file/edit_markdown', via: %i(get post)
  post 'html_file/create'
  get 'html_file/destroy'

  mount Blazer::Engine, at: 'blazer'

  # The priority is based upon order of creation:
  # first created -> highest priority.

  # Sample of regular route:
  #   match 'products/:id' => 'catalog#view'
  # Keep in mind you can assign values other than :controller and :action

  # Sample of named route:
  #   match 'products/:id/purchase' => 'catalog#purchase', :as => :purchase
  # This route can be invoked with purchase_url(:id => product.id)

  # Sample resource route (maps HTTP verbs to controller actions automatically):
  #   resources :products

  # Sample resource route with options:
  #   resources :products do
  #     member do
  #       get 'short'
  #       post 'toggle'
  #     end
  #
  #     collection do
  #       get 'sold'
  #     end
  #   end

  # Sample resource route within a namespace:
  #   namespace :admin do
  #     # Directs /admin/products/* to Admin::ProductsController
  #     # (app/controllers/admin/products_controller.rb)
  #     resources :products
  #   end

  # You can have the root of your site routed with "root"
  # just remember to delete public/index.html.
  root to: 'welcome#index'

  # See how all your routes lay out with "rake routes"

  # This is a legacy wild controller route that's not recommended for RESTful applications.
  # Note: This route will make all actions in every controller accessible via GET requests.
  # match ':controller(/:action(/:id(.:format)))'
  #
  # match legacy BY urls, but *only* those
  get '*path' => 'html_file#render_by_legacy_url', constraints: lambda { |req|
    is_legacy_url(req.path)
  }
end
