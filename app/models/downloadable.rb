class Downloadable < ApplicationRecord
  enum :doctype, {
    pdf: 0,
    html: 1,
    docx: 2,
    epub: 3,
    # mobi: 4, # not supported anymore, kept for historical reasons
    txt: 5,
    odt: 6,
    kwic: 7
  }
  belongs_to :object, polymorphic: true
  has_one_attached :stored_file # ActiveStorage

  # Renames the attached file (blob metadata only; the stored object is untouched), so cached files
  # generated under an older naming scheme are served under the current name.
  def rename_stored_file!(filename)
    blob = stored_file.blob
    blob.update!(filename: filename) unless blob.filename.to_s == filename
  end
end
