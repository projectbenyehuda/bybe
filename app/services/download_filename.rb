# frozen_string_literal: true

# Builds the filename for a downloaded text, collection, anthology, etc.:
# 'benyehuda_' followed by the title (Hebrew points dropped, unsafe characters replaced by '_',
# truncated to MAX_TITLE_LENGTH characters), then the extension. Returns a UTF-8 string;
# Rails encodes it in the Content-Disposition header (filename*=UTF-8''...).
class DownloadFilename < ApplicationService
  PREFIX = 'benyehuda'
  MAX_TITLE_LENGTH = 30
  # Niqqud and cantillation (U+0591..U+05C7, except the maqaf U+05BE, which acts as a separator
  # and so becomes '_'), plus geresh/gershayim, which sit inside words ("כ״ץ").
  DROPPED_CHARS = /[\u0591-\u05BD\u05BF-\u05C7\u05F3\u05F4]/
  UNSAFE_CHARS = /[^0-9א-תA-Za-z.\-]+/

  # @param title [String, nil] the work/collection title
  # @param ext [String] the extension without a leading dot, e.g. 'pdf' or 'kwic.txt'
  # @return [String]
  def call(title, ext)
    safe_title = title.to_s.encode(Encoding::UTF_8)
                      .gsub(DROPPED_CHARS, '')
                      .gsub(UNSAFE_CHARS, '_')
                      .gsub(/\A_+|_+\z/, '')[0, MAX_TITLE_LENGTH]
                      .delete_suffix('_')
    base = safe_title.empty? ? PREFIX : "#{PREFIX}_#{safe_title}"
    "#{base}.#{ext}"
  end
end
