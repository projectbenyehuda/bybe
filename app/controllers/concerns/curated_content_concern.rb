# frozen_string_literal: true

# Determines which texts have curated content: an approved tagging, an approved external link, or
# another work that is about them.
module CuratedContentConcern
  extend ActiveSupport::Concern

  private

  # Sets @curated_content, which manifestation/_work_top and manifestation/read check, to link to the curated content
  def prep_curated_content(manifestation)
    @curated_content = curated_manifestation_ids([manifestation.id]).include?(manifestation.id)
  end

  # The subset of the given manifestation ids having curated content, as a Set. Takes many ids at once so that
  # a collection's texts can all be checked in a fixed number of queries.
  def curated_manifestation_ids(ids)
    tagged = Tagging.approved.where(taggable_type: 'Manifestation', taggable_id: ids).pluck(:taggable_id)
    # a publisher link is a "made available by" credit, not curated content
    linked = ExternalLink.status_approved.where.not(linktype: :publisher_site)
                         .where(linkable_type: 'Manifestation', linkable_id: ids).pluck(:linkable_id)
    # aboutnesses are recorded against the text's Work or Expression, not against the Manifestation itself
    texts = Manifestation.where(id: ids)
    work_written_about = texts.joins(expression: { work: :aboutnesses }).pluck(:id)
    expression_written_about = texts.joins(expression: :aboutnesses).pluck(:id)
    Set.new(tagged + linked + work_written_about + expression_written_about)
  end
end
