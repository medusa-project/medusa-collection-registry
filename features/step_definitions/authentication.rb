# frozen_string_literal: true

# Authentication step definitions for Medusa.
# Uses OmniAuth Developer Strategy instead of the
# legacy OmniAuth Identity strategy.

Given /^I am logged in as '([^']*)'$/ do |uid|
  login_user(uid: uid)
end

Given /^I am logged in as an? (.*)$/ do |type|
  login_user(uid: "#{type}@example.com")
end

Given /^I relogin as (.*)$/ do |login_type|
  step 'I logout'
  step "I am logged in as #{login_type}"
end

Given /^I am not logged in$/ do
  visit logout_path
end

Then /^I should be on the login page$/ do
  expect(page).to have_current_path(login_path)
end

Given /^I logout$/ do
  visit logout_path
end

Given(/^I provide basic authentication$/) do
  page.driver.browser.authorize 'machine_user', 'machine_password'
end

private

# Authenticate a test user through OmniAuth Developer.
def login_user(opts = {})
  raise 'Authentication mocking requires the test environment' unless Rails.env.test?

  opts[:email] ||= opts[:uid] if opts[:uid]

  # Preserve existing FactoryBot users and role conventions.
  user = User.find_by(uid: opts[:uid]) ||
         FactoryBot.create(:user, opts)

  # Configure the authentication response expected by
  # SessionsController#create.
  OmniAuth.config.mock_auth[:developer] =
    OmniAuth::AuthHash.new(
      provider: 'developer',
      uid: user.uid,
      info: {
        email: user.email,
        name: user.netid
      }
    )

  # Initiate the OmniAuth request phase.
  # Test mode automatically redirects to the callback.
  visit '/auth/developer'

  # Verify that the login flow reached its expected destination.
  expect(page).to have_current_path(root_path)

  # Fail immediately if authentication was unsuccessful.
  # Avoid allowing public-page scenarios to pass anonymously.
  expect(page).to have_no_current_path(login_path)
  expect(page).to have_no_current_path('/auth/failure')

  if Capybara.current_driver == :rack_test
    session = page.driver.request.env['rack.session']

    expect(session[:current_user_id]).to eq(user.id),
      "OmniAuth failed to establish a session for #{user.uid}"
  end
end
