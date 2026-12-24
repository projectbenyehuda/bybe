# frozen_string_literal: true

# Service to prepare HTML with chapter navigation for a manifestation
# Extracts chapter headings, annotates them with anchors, and generates navigation data
class ManifestationHtmlWithChapters < ApplicationService
  include Rails.application.routes.url_helpers
  include ActionView::Helpers::SanitizeHelper

  # @param manifestation [Manifestation] The manifestation to process
  # @return [Hash] Contains :html, :chapters, and :selected_chapter
  def call(manifestation)
    lines = manifestation.markdown.lines
    tmphash = {}
    chapters = [] # TODO: add sub-chapters, indenting two nbsps in dropdown

    ch_count = 0
    # annotate headings in reverse order, to avoid offsetting the next heading
    manifestation.heading_lines.reverse.each do |linenum|
      ch_count += 1
      insert_text = "<a name=\"ch#{linenum}\" class=\"ch_anch\" id=\"ch#{linenum}\">&nbsp;</a>\r\n"
      lines.insert(linenum, insert_text)
      tmphash[ch_count.to_s.rjust(4, '0') + SanitizeHeading.call(lines[linenum + 1][2..].strip)] = linenum.to_s
    end
    tmphash.keys.reverse.map { |k| chapters << [k[4..], tmphash[k]] }

    html = MarkdownToHtml.call(lines.join)
    html = MakeHeadingIdsUnique.call(html)

    # Extract first footnote reference if present
    footnote_result = ExtractFirstFootnoteReference.call(manifestation.markdown, html)
    html = footnote_result[:cleaned_html]
    footnote_html = footnote_result[:footnote_html]

    # add permalinks
    permalink_base_url = manifestation_url(manifestation)
    html.gsub!(%r{<(h[23])(.*?) id="(.*?)"(.*?)>(.*?)</\1>}) do
      tag, before_id, id, after_id, heading = Regexp.last_match.captures
      button = ApplicationController.helpers.permalink_button("#{permalink_base_url}##{id}")
      "<#{tag}#{before_id} id=\"#{id}\"#{after_id}>#{heading} #{button}</#{tag}>"
    end

    {
      html: html,
      chapters: chapters,
      title_footnote: footnote_html
    }
  end
end
