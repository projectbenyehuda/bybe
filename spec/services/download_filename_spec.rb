# frozen_string_literal: true

require 'rails_helper'

describe DownloadFilename do
  subject(:filename) { described_class.call(title, ext) }

  let(:ext) { 'pdf' }

  context 'with a short Hebrew title' do
    let(:title) { 'שירים' }

    it { is_expected.to eq 'benyehuda_שירים.pdf' }

    it 'is a UTF-8 string' do
      expect(filename.encoding).to eq Encoding::UTF_8
      expect(filename).to be_valid_encoding
    end
  end

  context 'with spaces and punctuation' do
    let(:title) { 'שירים, "חדשים" (כרך א\')' }

    it 'replaces runs of unsafe characters with a single underscore and trims the ends' do
      expect(filename).to eq 'benyehuda_שירים_חדשים_כרך_א.pdf'
    end
  end

  context 'with niqqud' do
    let(:title) { 'שָׁלוֹם' }

    it 'strips the niqqud rather than turning it into underscores' do
      expect(filename).to eq 'benyehuda_שלום.pdf'
    end
  end

  context 'with a title longer than 30 characters' do
    let(:title) { "#{'א' * 25} #{'ב' * 25}" }

    it 'truncates the title part to 30 characters' do
      expect(filename).to eq "benyehuda_#{'א' * 25}_#{'ב' * 4}.pdf"
    end

    it 'does not leave a trailing underscore at the cut point' do
      expect(described_class.call("#{'א' * 29} ב", 'pdf')).to eq "benyehuda_#{'א' * 29}.pdf"
    end
  end

  context 'with gershayim and maqaf' do
    let(:title) { 'כ״ץ בן־גוריון' }

    it 'drops gershayim inside a word and treats the maqaf as a separator' do
      expect(filename).to eq 'benyehuda_כץ_בן_גוריון.pdf'
    end
  end

  context 'with the kwic doctype' do
    let(:title) { 'שירים' }
    let(:ext) { 'kwic' }

    it 'uses a .txt extension so the file opens as plain text' do
      expect(filename).to eq 'benyehuda_שירים.kwic.txt'
    end
  end

  context 'with a blank or entirely unsafe title' do
    let(:title) { '???' }

    it { is_expected.to eq 'benyehuda.pdf' }
  end

  context 'with a nil title' do
    let(:title) { nil }

    it { is_expected.to eq 'benyehuda.pdf' }
  end
end
