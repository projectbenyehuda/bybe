# frozen_string_literal: true

module Lexicon
  # Swaps the legacy NLI and Heksherim logos in a piece of lexicon HTML for the transparent versions
  # the bio editors now insert (GH #1851; see LexiconHelper::BIO_LOGOS). Only the matching <img>
  # tags are rewritten, by regex: re-serializing through Nokogiri would reformat the whole bio.
  # The new logos have different proportions, so a pixel height is recomputed from the width (or,
  # with no width, the width from the height); the width the editor chose is kept.
  class ReplaceLegacyLogos < ApplicationService
    # legacy path => [new path, new width / height]
    LOGOS = {
      '/lex/nli.png' => ['/lex/nli-logo.png', 600.0 / 200],
      '/lex/heksherim-mainlogo-300x139.jpg' => ['/lex/heksherim-logo.png', 600.0 / 272]
    }.freeze

    # The src as stored by AttachImages, or as an absolute URL on our own site
    SRC_PATTERN = %r{
      (\bsrc\s*=\s*)(["'])
      (?:https?://(?:www\.)?benyehuda\.org)?(#{LOGOS.keys.map { |k| Regexp.escape(k) }.join('|')})
      \2
    }xi

    def call(html)
      return html if html.blank?

      html.gsub(/<img\b[^>]*>/i) do |tag|
        match = SRC_PATTERN.match(tag)
        next tag if match.nil?

        new_src, ratio = LOGOS[match[3]]
        tag = tag.sub(SRC_PATTERN) { "#{Regexp.last_match(1)}#{Regexp.last_match(2)}#{new_src}#{Regexp.last_match(2)}" }
        fix_dimensions(tag, ratio)
      end
    end

    private

    def fix_dimensions(tag, ratio)
      width = pixel_attr(tag, 'width')
      height = pixel_attr(tag, 'height')

      if width && height
        set_attr(tag, 'height', (width / ratio).round)
      elsif height
        "#{tag.sub(%r{\s*/?>\z}, '')} width=\"#{(height * ratio).round}\"#{tag[%r{\s*/?>\z}]}"
      else
        tag
      end
    end

    # The attribute's value when it is a plain pixel count, else nil (absent, or e.g. "50%")
    def pixel_attr(tag, name)
      value = tag[%r{(?<![\w-])#{name}\s*=\s*["']?(\d+)["']?(?=[\s>/])}i, 1]
      value&.to_i
    end

    def set_attr(tag, name, value)
      tag.sub(/((?<![\w-])#{name}\s*=\s*["']?)\d+/i) { "#{Regexp.last_match(1)}#{value}" }
    end
  end
end
