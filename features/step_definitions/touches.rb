# frozen_string_literal: true

When(/^I touch a model the associated model's timestamp is updated for:$/) do |table|
  table.raw.each do |source_factory, targets|
    targets.split(',').map(&:strip).each do |target|
      source = FactoryBot.create(
        source_factory.to_sym,
        updated_at: 1.day.ago
      )

      source.touch

      # Reload both records so timestamps are compared using
      # PostgreSQL's persisted microsecond precision.
      source.reload

      associated = source.public_send(
        "reload_#{target}"
      )

      expect(associated).not_to be_nil

      associated.reload

      expect(associated.updated_at)
        .to be >= source.updated_at
    end
  end
end