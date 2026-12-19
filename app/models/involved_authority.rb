# frozen_string_literal: true

# This record represent relation between authorities and texts. Text can be represented either as Work or Expression
# instance, but not both.
class InvolvedAuthority < ApplicationRecord
  belongs_to :authority, inverse_of: :involved_authorities
  belongs_to :item, polymorphic: true, inverse_of: :involved_authorities, optional: false

  enum :role, {
    author: 0,
    editor: 1,
    illustrator: 2,
    translator: 3,
    photographer: 4,
    designer: 5,
    contributor: 6,
    other: 7,
    annotator: 8
  }, prefix: true

  WORK_ROLES = (roles.keys - %w(translator)).freeze
  EXPRESSION_ROLES = (roles.keys - %w(author)).freeze
  VISUAL_ARTIST_ROLES = %w(illustrator photographer designer).freeze
  ROLES_PRESENTATION_ORDER = %w(
    author illustrator photographer annotator translator editor designer contributor other
  ).freeze

  validates :role, presence: true
  validates :role, inclusion: WORK_ROLES, if: ->(ia) { ia.item.is_a? Work }
  validates :role, inclusion: EXPRESSION_ROLES, if: ->(ia) { ia.item.is_a? Expression }
  validates :authority_id, uniqueness: { scope: %i(item_type item_id role) }

  after_commit :update_manifestation_responsibility_statement, on: %i[create update destroy]

  private

  def update_manifestation_responsibility_statement
    manifestation_ids = find_related_manifestation_ids
    UpdateManifestationResponsibilityStatementsJob.perform_later(manifestation_ids) unless manifestation_ids.empty?
  end

  def find_related_manifestation_ids
    case item
    when Work
      item.expressions.joins(:manifestations).pluck('manifestations.id').uniq
    when Expression
      item.manifestations.pluck(:id)
    else
      []
    end
  end
end
