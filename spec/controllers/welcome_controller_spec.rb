require 'rails_helper'

describe WelcomeController do
  describe '#index' do
    subject { get :index }

    before do
      create_list(:manifestation, 5)
    end

    it { is_expected.to be_successful }

    context 'when featured author present' do
      before do
        create_list(:featured_author, 3)
      end

      it { is_expected.to be_successful }
    end

    context 'when it is already the next day in Israel, but not on the host' do
      include ActiveSupport::Testing::TimeHelpers

      render_views false

      let(:new_year) { Date.new(2027, 1, 1) }

      around do |example|
        original_tz = ENV.fetch('TZ', nil)
        ENV['TZ'] = 'UTC'
        example.run
      ensure
        ENV['TZ'] = original_tz
      end

      # Creates features ending yesterday and starting today, by the Israeli calendar; returns the latter's subject
      def create_features(feature_class, association, ended, started)
        feature_class.create!(association => ended, fromdate: new_year - 7, todate: new_year - 1)
        feature_class.create!(association => started, fromdate: new_year, todate: new_year + 7)
        started
      end

      it 'features what is due by the Israeli calendar' do
        # without the features the factories add by default, which may be current as well
        contents = create_list(:featured_content, 2, featured_content_features: [])
        authors = create_list(:featured_author, 2, featurings: [])
        content = create_features(FeaturedContentFeature, :featured_content, *contents)
        author = create_features(FeaturedAuthorFeature, :featured_author, *authors)
        volunteers = Array.new(2) { |i| VolunteerProfile.create!(name: "Volunteer #{i}", bio: 'Bio') }
        volunteer = create_features(VolunteerProfileFeature, :volunteer_profile, *volunteers)

        travel_to(Time.utc(2026, 12, 31, 22, 30)) { get :index } # 00:30 on January 1st in Israel

        expect(assigns(:featured_content)).to eq content
        expect(assigns(:featured_author)).to eq author
        expect(assigns(:featured_volunteer)).to eq volunteer
      end
    end

    context 'when authorities with do_not_feature exist' do
      render_views false

      before do
        create(:manifestation, author: create(:authority, :with_image, do_not_feature: true))
        5.times { create(:manifestation, author: create(:authority, :with_image, do_not_feature: false)) }
        get :index
      end

      it 'excludes authorities with do_not_feature from random authors carousel' do
        random_authors = assigns(:random_authors)
        non_featurable_ids = Authority.where(do_not_feature: true).pluck(:id)

        random_authors.each do |author|
          expect(non_featurable_ids).not_to include(author.id)
        end
      end
    end

    context 'when an authority appears in the most-popular authors carousel' do
      render_views false

      let!(:popular_authority) { create(:authority, :with_image) }
      let!(:other_authorities) { create_list(:authority, 2, :with_image) }
      let!(:workless_authority) { create(:authority, :with_image) }

      before do
        ([popular_authority] + other_authorities).each { |a| create(:manifestation, author: a) }
      end

      before do
        create_list(:ahoy_event, 3, :with_item, item: popular_authority, name: 'view')
        get :index
      end

      it 'includes it in the most-popular authors carousel' do
        expect(assigns(:pop_authors)).to include(popular_authority)
      end

      it 'excludes it from the random authors carousel' do
        expect(assigns(:random_authors)).not_to include(popular_authority)
      end

      it 'still offers the remaining featurable authorities as random authors' do
        expect(assigns(:random_authors)).to match_array(other_authorities)
      end

      it 'excludes authorities without published works from the random authors carousel' do
        expect(assigns(:random_authors)).not_to include(workless_authority)
      end
    end
  end

  describe '#featured_author_popup' do
    subject { get :featured_author_popup, params: { id: featured_author.id } }

    context 'when featured author is male' do
      let(:featured_author) do
        create(:featured_author, person: create(:person, gender: :male))
      end

      it { is_expected.to be_successful }
    end

    context 'when featured author is female' do
      let(:featured_author) do
        create(:featured_author, person: create(:person, gender: :female))
      end

      it { is_expected.to be_successful }
    end
  end

  describe '#featured_popup' do
    subject { get :featured_popup, params: { id: featured_content.id } }

    let(:featured_content) { create(:featured_content) }

    it { is_expected.to be_successful }
  end

  describe '#contact' do
    subject { get :contact }

    it { is_expected.to be_successful }
  end

  describe '#submit_contact' do
    let(:email) { 'john.doe@test.com' }
    let(:ziburit) { 'ביאליק' }
    let(:errors) { assigns(:errors) }

    let(:params) do
      {
        name: 'John Doe',
        phone: '123456789',
        email: email,
        topic: 'other',
        body: 'Topic',
        rtopic: 'other',
        ziburit: ziburit
      }
    end

    subject(:request) { post :submit_contact, params: params, format: :js }

    before do
      allow(Notifications).to receive(:contact_form_submitted).and_call_original
      request
    end

    context 'when everything is OK' do
      it { is_expected.to be_successful }
      it { expect(errors).to be_empty }
      it { expect(Notifications).to have_received(:contact_form_submitted).once }
    end

    context 'when email is missing' do
      let(:email) { ' ' }

      it { is_expected.to be_successful }
      it { expect(errors).to eq([I18n.t('welcome.submit_contact.email_missing')]) }
      it { expect(Notifications).not_to have_received(:contact_form_submitted) }
    end

    context 'when control question failed' do
      let(:ziburit) { 'WRONG' }

      it { is_expected.to be_successful }
      it { expect(errors).to eq([I18n.t('welcome.submit_contact.ziburit_failed')]) }
      it { expect(Notifications).not_to have_received(:contact_form_submitted) }
    end

    context 'when email is from a blocked domain' do
      %w(spammer@example.com spammer@mailinator.com Spammer@Mailinator.COM).each do |blocked_email|
        context "with #{blocked_email}" do
          let(:email) { blocked_email }

          it { is_expected.to be_successful }
          it { expect(errors).to be_empty }
          it { expect(Notifications).not_to have_received(:contact_form_submitted) }
        end
      end
    end

    context 'when email only resembles a blocked domain' do
      let(:email) { 'someone@example.com.il' }

      it { expect(errors).to be_empty }
      it { expect(Notifications).to have_received(:contact_form_submitted).once }
    end
  end
end
