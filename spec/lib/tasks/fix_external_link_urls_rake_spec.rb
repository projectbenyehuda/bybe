# frozen_string_literal: true

require 'rails_helper'
require 'rake'

RSpec.describe 'fix_external_link_urls rake task', :silence_stdout do
  before(:all) do
    Rake.application.rake_require 'tasks/fix_external_link_urls'
    Rake::Task.define_task(:environment)
  end

  let(:task) { Rake::Task['fix_external_link_urls'] }

  before { task.reenable }

  # Such URLs can no longer be saved through the model
  def stored_link(url)
    create(:external_link, linktype: :other).tap { |link| link.update_columns(url: url, updated_at: 1.year.ago) }
  end

  it 'only reports what it would change, without the apply argument' do
    link = stored_link(' https://example.com/a')

    expect { task.invoke }.to output(/ExternalLink #{link.id}: .*1 URLs would be repaired \(dry run/m).to_stdout
    expect(link.reload.url).to eq(' https://example.com/a')
  end

  {
    ' https://example.com/a' => 'https://example.com/a',
    'https://example.com/a ' => 'https://example.com/a',
    '(https://example.com/a/)' => 'https://example.com/a/'
  }.each do |stored, repaired|
    it "repairs #{stored.inspect}" do
      link = stored_link(stored)

      task.invoke('apply')

      expect(link.reload.url).to eq(repaired)
    end
  end

  it 'does not touch updated_at, which would bring old links back into the newsfeed' do
    link = stored_link(' https://example.com/a')

    task.invoke('apply')

    expect(link.reload.updated_at).to be < 11.months.ago
  end

  it 'leaves parentheses that belong to the URL alone' do
    link = stored_link('https://he.wikipedia.org/wiki/Example_(book)')

    task.invoke('apply')

    expect(link.reload.url).to eq('https://he.wikipedia.org/wiki/Example_(book)')
  end

  it 'reports a URL that is still invalid without changing it' do
    link = stored_link(' example.com')

    expect { task.invoke('apply') }
      .to output(/INVALID ExternalLink #{link.id}: .*0 URLs repaired.*1 invalid URLs left/m).to_stdout
    expect(link.reload.url).to eq(' example.com')
  end
end
