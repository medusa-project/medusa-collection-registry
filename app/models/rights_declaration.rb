# frozen_string_literal: true

class RightsDeclaration < ApplicationRecord
  belongs_to :rights_declarable,
             polymorphic: true,
             touch: true

  before_validation :set_defaults
  before_validation :maybe_clear_custom_copyright

  cattr_accessor :rights_bases,
                 :default_rights_basis,
                 :copyright_jurisdictions,
                 :default_copyright_jurisdiction,
                 :copyright_statements,
                 :default_copyright_statement,
                 :access_restrictions,
                 :default_access_restrictions,
                 instance_accessor: false

  # Load rights configuration and normalize hash keys so that
  # stored string values can be used to look up display labels.
  def self.load_rights_data
    rights_yaml = Settings.rights_fields.to_h.with_indifferent_access

    %i[
      rights_bases
      default_rights_basis
      copyright_jurisdictions
      default_copyright_jurisdiction
      copyright_statements
      default_copyright_statement
      access_restrictions
      default_access_restrictions
    ].each do |field|
      value = rights_yaml[field]

      if value.is_a?(Config::Options) || value.is_a?(Hash)
        value = value.to_h.stringify_keys
      end

      public_send("#{field}=", value)
    end
  end

  load_rights_data

  def set_defaults
    self.rights_basis ||= self.class.default_rights_basis

    self.copyright_jurisdiction ||=
      self.class.default_copyright_jurisdiction

    self.access_restrictions ||=
      self.class.default_access_restrictions
  end

  validates_inclusion_of :rights_basis,
                         in: ->(_) {
                           rights_bases
                         }

  validates_inclusion_of :copyright_jurisdiction,
                         in: ->(_) {
                           copyright_jurisdictions.stringify_keys.keys
                         }

  validates_inclusion_of :copyright_statement,
                         in: ->(_) {
                           copyright_statements.stringify_keys.keys
                         },
                         allow_blank: true

  validates_inclusion_of :access_restrictions,
                         in: ->(_) {
                           access_restrictions.stringify_keys.keys
                         }

  validates_presence_of :custom_copyright_statement,
                        if: ->(rights_declaration) {
                          rights_declaration.custom_copyright?
                        }

  validates_absence_of :custom_copyright_statement,
                       unless: ->(rights_declaration) {
                         rights_declaration.custom_copyright?
                       }

  def copyright_jurisdiction_text
    self.class.copyright_jurisdictions[copyright_jurisdiction]
  end

  def copyright_statement_text
    self.class.copyright_statements[copyright_statement]
  end

  def access_restrictions_text
    self.class.access_restrictions[access_restrictions]
  end

  def self.custom_copyright_key
    'cus'
  end

  def custom_copyright?
    copyright_statement == self.class.custom_copyright_key
  end

  def maybe_clear_custom_copyright
    self.custom_copyright_statement = '' unless custom_copyright?
  end
end