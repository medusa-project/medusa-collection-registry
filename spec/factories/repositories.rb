# frozen_string_literal: true

FactoryBot.define do
  factory :repository do
    sequence(:title) { |n| "Repository Title #{n}" }

    url { "" }
    email { "repository@test.com" }
    active_start_date { Date.today }
    active_end_date { Date.today + 1.year }

    institution

    # Keep repository permissions consistent with Cucumber fixtures.
    # GroupResolver::Test uses this group for manager authorization.
    ldap_admin_domain { 'uofi' }
    ldap_admin_group { 'manager' }

    trait :with_manager do
      transient do
        manager { nil }
      end

      after(:create) do |repository, evaluator|
        if evaluator.manager
          allow(repository)
            .to receive(:manager?)
            .with(evaluator.manager)
            .and_return(true)
        end
      end
    end
  end
end