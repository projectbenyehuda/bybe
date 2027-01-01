# frozen_string_literal: true

require 'zip'

# rubyzip 3 writes ZIP64 archives by default. Some DOCX readers reject them, and the extra header bytes
# displace the 'mimetype' contents that ODF readers look for at a fixed offset.
# We never produce files anywhere near the 4GB limit that ZIP64 lifts.
# see https://github.com/ruby-docx/docx/issues/168
Zip.write_zip64_support = false
