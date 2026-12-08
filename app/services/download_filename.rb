# frozen_string_literal: true

# Builds the filename for a downloaded text, collection, anthology, etc.:
# 'benyehuda_<title>.<ext>', where the title has Hebrew points dropped, unsafe characters replaced
# by '_', and is truncated to MAX_TITLE_LENGTH characters. If nothing of the title survives, the
# name is just 'benyehuda.<ext>'. Returns a UTF-8 string; Rails encodes it in the
# Content-Disposition header (filename*=UTF-8''...).
class DownloadFilename < ApplicationService
  PREFIX = 'benyehuda'
  MAX_TITLE_LENGTH = 30
  # Niqqud and cantillation (U+0591..U+05C7, except the maqaf U+05BE, which acts as a separator
  # and so becomes '_'), plus geresh/gershayim, which sit inside words ("כ״ץ").
  DROPPED_CHARS = /[\u0591-\u05BD\u05BF-\u05C7\u05F3\u05F4]/
  UNSAFE_CHARS = /[^0-9א-תA-Za-z.\-]+/
  # Downloadable doctypes whose file extension differs from the doctype name.
  # KWIC concordances are plain text, so give them a .txt extension that opens anywhere.
  EXTENSIONS = { 'kwic' => 'kwic.txt' }.freeze

  # @param title [String, nil] the work/collection title
  # @param doctype [String] a Downloadable doctype, e.g. 'pdf' or 'kwic'
  # @return [String]
  def call(title, doctype)
    safe_title = title.to_s.encode(Encoding::UTF_8)
                      .gsub(DROPPED_CHARS, '')
                      .gsub(UNSAFE_CHARS, '_')
                      .gsub(/\A_+|_+\z/, '')[0, MAX_TITLE_LENGTH]
                      .delete_suffix('_')
    base = safe_title.empty? ? PREFIX : "#{PREFIX}_#{safe_title}"
    "#{base}.#{EXTENSIONS.fetch(doctype, doctype)}"
  end
end
