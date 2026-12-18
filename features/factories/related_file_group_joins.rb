# frozen_string_literal: true

FactoryBot.define do
  factory :related_file_group_join do
    association :source_file_group, factory: :file_group
    association :target_file_group, factory: :file_group
  end
end