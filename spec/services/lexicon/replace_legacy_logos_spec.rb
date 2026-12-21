# frozen_string_literal: true

require 'rails_helper'

# GH #1851: the NLI and Heksherim logos in migrated entries point at the old, opaque files in
# public/lex; swap them for the transparent versions, leaving the rest of the HTML untouched.
describe Lexicon::ReplaceLegacyLogos do
  subject(:result) { described_class.call(html) }

  context 'with the NLI logo as the migrated entries carry it' do
    let(:html) do
      '<td><a href="https://www.nli.org.il/x" target="_blank">' \
        '<img src="/lex/nli.png" data-border="0" width="150" height="45" /><br /> פלוני בספריה הלאומית</a></td>'
    end

    it 'points it at the new file and fixes the height to the new aspect ratio' do
      expect(result).to eq '<td><a href="https://www.nli.org.il/x" target="_blank">' \
                           '<img src="/lex/nli-logo.png" data-border="0" width="150" height="50" />' \
                           '<br /> פלוני בספריה הלאומית</a></td>'
    end
  end

  context 'with the Heksherim logo' do
    let(:html) do
      'לקסיקון הקשרים לספרות ישראלית <img src="/lex/heksherim-mainlogo-300x139.jpg" ' \
        'data-border="0" width="64" height="30" /></a>'
    end

    it 'points it at the new file and fixes the height' do
      expect(result).to eq 'לקסיקון הקשרים לספרות ישראלית <img src="/lex/heksherim-logo.png" ' \
                           'data-border="0" width="64" height="29" /></a>'
    end
  end

  it 'derives the width from the height when only the height is given' do
    expect(described_class.call('<img height="30" src="/lex/nli.png">'))
      .to eq '<img height="30" src="/lex/nli-logo.png" width="90">'
  end

  it 'leaves the dimensions alone when there are none, or the width is not in pixels' do
    expect(described_class.call('<img src="/lex/nli.png">')).to eq '<img src="/lex/nli-logo.png">'
    expect(described_class.call('<img src="/lex/nli.png" width="50%">'))
      .to eq '<img src="/lex/nli-logo.png" width="50%">'
  end

  it 'handles single quotes, upper-case tags and an absolute URL on our own site' do
    expect(described_class.call("<IMG SRC='https://benyehuda.org/lex/nli.png' WIDTH='150' HEIGHT='45'>"))
      .to eq "<IMG SRC='/lex/nli-logo.png' WIDTH='150' HEIGHT='50'>"
  end

  it 'replaces every occurrence' do
    expect(described_class.call('<img src="/lex/nli.png"> <img src="/lex/nli.png">'))
      .to eq '<img src="/lex/nli-logo.png"> <img src="/lex/nli-logo.png">'
  end

  it 'leaves other images, and text that merely mentions the file, untouched' do
    html = '<img src="/lex/nli.png.bak" width="1" height="1"> ' \
           '<img src="/files/lex/3/nli.png" width="10" height="10"> see /lex/nli.png'
    expect(described_class.call(html)).to eq html
  end

  it 'returns nil and blank values as they are' do
    expect(described_class.call(nil)).to be_nil
    expect(described_class.call('')).to eq ''
  end
end
