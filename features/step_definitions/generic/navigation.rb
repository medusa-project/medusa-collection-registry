# frozen_string_literal: true

# Generic navigation helpers.
# Medusa Collection Registry - Rails 8.1 / Ruby 3.4.
#
# Use Capybara's waiting path assertions to accommodate
# asynchronous browser navigation and JavaScript requests.

When /^I go to the (.*) index page$/ do |object_type|
  visit generic_collection_path(object_type)
end

Then /^I should be on the (.*) index page$/ do |object_type|
  expect(page).to have_current_path(
    generic_collection_path(object_type),
    ignore_query: true
  )
end

When /^I view the (.*) with (.*) '([^']*)'$/ do |object_type, key, value|
  visit generic_object_path(object_type, key, value)
end

When /^I view JSON for the (.*) with (.*) '([^']*)'$/ do |object_type, key, value|
  visit generic_object_path(
    object_type,
    key,
    value,
    format: 'json'
  )
end

Then /^I should be on the view page for the (.*) with (.*) '([^']*)'$/ do |object_type, key, value|
  expect(page).to have_current_path(
    generic_object_path(object_type, key, value),
    ignore_query: true
  )
end

Then(/^I should be on the view page for the (.*) with (.*) '([^']*)' in '([^']*)' format$/) do |object_type, key, value, format|
  expect(page).to have_current_path(
    generic_object_path(
      object_type,
      key,
      value,
      format: format
    ),
    ignore_query: true
  )
end

When /^I edit the (.*) with (.*) '([^']*)'$/ do |object_type, key, value|
  visit generic_object_path(
    object_type,
    key,
    value,
    prefix: 'edit'
  )
end

Then /^I should be on the edit page for the (.*) with (.*) '([^']*)'$/ do |object_type, key, value|
  expect(page).to have_current_path(
    generic_object_path(
      object_type,
      key,
      value,
      prefix: 'edit'
    ),
    ignore_query: true
  )
end

Then /^I should be on the update page for the (.*) with (.*) '([^']*)'$/ do |object_type, key, value|
  expect(page).to have_current_path(
    generic_object_path(object_type, key, value),
    ignore_query: true
  )
end

Then /^I should be on the new (.*) page$/ do |object_type|
  expected_path = public_send(
    "new_#{object_type.gsub(' ', '_')}_path"
  )

  expect(page).to have_current_path(
    expected_path,
    ignore_query: true
  )
end

When /^I go to the new (.*) page$/ do |object_type|
  visit public_send(
    "new_#{object_type.gsub(' ', '_')}_path"
  )
end

Then /^I should be on the create (.*) page$/ do |object_type|
  expect(page).to have_current_path(
    generic_collection_path(object_type),
    ignore_query: true
  )
end

Given /^I am editing an? (.*)$/ do |object_type|
  object = FactoryBot.create(
    object_type.gsub(' ', '_')
  )

  visit edit_polymorphic_path(object)
end

def generic_collection_path(object_type, prefix: nil)
  path_prefix = prefix ? "#{prefix}_" : ''

  send(
    :"#{path_prefix}#{object_type.gsub(' ', '_').pluralize}_path"
  )
end

def class_for_object_type(object_type)
  Kernel.const_get(
    object_type.gsub(' ', '_').camelize.singularize
  )
end

def find_object(object_type, key, value)
  klass = class_for_object_type(object_type)

  klass.find_by(
    key.gsub(' ', '_') => value
  )
end

def find_or_create_object(object_type, key, value)
  find_object(object_type, key, value) ||
    FactoryBot.create(
      object_type.gsub(' ', '_'),
      key => value
    )
end

# Use polymorphic paths for standard Rails resource routes.
def generic_object_path(object_type, key, value, prefix: nil, format: nil)
  path_prefix = prefix ? "#{prefix}_" : ''

  send(
    :"#{path_prefix}polymorphic_path",
    find_object(object_type, key, value),
    format: format
  )
end

# Use the specific object type for non-standard route prefixes.
def specific_object_path(object_type, key, value, prefix: nil)
  path_prefix = prefix ? "#{prefix}_" : ''

  send(
    :"#{path_prefix}#{object_type.gsub(' ', '_')}_path",
    find_object(object_type, key, value)
  )
end