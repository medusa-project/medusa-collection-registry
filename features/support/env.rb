# frozen_string_literal: true

# Medusa Cucumber support: Rails 8.1 / Ruby 3.4.

# Start coverage before Rails loads, only when requested.
if ENV['CUCUMBER_COVERAGE'] == '1'
  require 'simplecov'
  SimpleCov.start 'rails'
end

require 'cucumber/rails'
require 'json_spec/cucumber'
require 'sunspot_test/cucumber'
require 'capybara/email'
require 'fileutils'
require 'rspec/expectations'
require 'selenium-webdriver'
require 'omniauth'
require 'factory_bot_rails'

# Safety check: Cucumber must never run against
# Development, Demo or Production environments.
raise 'Cucumber must run in the test environment' unless Rails.env.test?

# FactoryBot configuration.
#
# FactoryBot Rails automatically loads factories from spec/factories
# when Rails initializes.
#
# Medusa maintains separate factories for Cucumber and RSpec.
# Explicitly select the Cucumber factory directory and reload the
# factory registry to remove previously loaded RSpec definitions.
#
# This configuration is restricted to the Cucumber process and
# does not affect the standalone RSpec test suite.
FactoryBot.definition_file_paths = [
  Rails.root.join('features', 'factories').to_s
]

FactoryBot.reload

World(Capybara::Email::DSL)
World(RSpec::Matchers)

# Support both legacy .should and modern expect assertions.
RSpec::Expectations.configuration.syntax = %i[expect should]

# OmniAuth Developer Strategy authentication.
# Replaces the legacy OmniAuth Identity authentication
# previously used by Cucumber.
OmniAuth.config.test_mode = true

# Allow GET requests to initiate OmniAuth during testing.
# OmniAuth 2.x otherwise defaults to POST requests.
# This configuration is restricted to Cucumber.
OmniAuth.config.allowed_request_methods = %i[get post]

# Suppress GET request warnings in the test environment.
OmniAuth.config.silence_get_warning = true

# Reset mocked authentication before each scenario.
Before do
  OmniAuth.config.mock_auth[:developer] = nil
end

# Prevent mocked authentication from leaking between scenarios.
After do
  OmniAuth.config.mock_auth[:developer] = nil
end

# Capybara configuration.
Capybara.default_selector = :css
Capybara.match = :prefer_exact
Capybara.server = :puma
Capybara.default_driver = :rack_test

# Chromium installed in the Docker test image.
CHROMIUM_BINARY = ENV.fetch('CHROME_BIN', '/usr/bin/chromium')

# Preserve the download directory used by existing steps.
CAPYBARA_DOWNLOAD_DIR =
  Rails.root.join('tmp', 'test-downloads').to_s

# Headless Chromium for JavaScript scenarios.
Capybara.register_driver(:medusa_headless_chrome) do |app|
  options = Selenium::WebDriver::Chrome::Options.new
  options.binary = CHROMIUM_BINARY

  options.add_argument('--headless=new')
  options.add_argument('--no-sandbox')
  options.add_argument('--disable-dev-shm-usage')
  options.add_argument('--window-size=1600,1200')

  Capybara::Selenium::Driver.new(
    app,
    browser: :chrome,
    options: options
  )
end

# Headless Chromium with file downloads enabled.
Capybara.register_driver(:selenium_chrome_headless_downloading) do |app|
  options = Selenium::WebDriver::Chrome::Options.new
  options.binary = CHROMIUM_BINARY

  options.add_argument('--headless=new')
  options.add_argument('--no-sandbox')
  options.add_argument('--disable-dev-shm-usage')
  options.add_argument('--window-size=1600,1200')

  options.add_preference(
    'download.default_directory',
    CAPYBARA_DOWNLOAD_DIR
  )

  options.add_preference('download.prompt_for_download', false)
  options.add_preference('download.directory_upgrade', true)
  options.add_preference('safebrowsing.enabled', true)

  Capybara::Selenium::Driver.new(
    app,
    browser: :chrome,
    options: options
  )
end

# Default browser for JavaScript scenarios.
Capybara.javascript_driver = :medusa_headless_chrome

# Preserve legacy browser tags using headless Chromium.
%w[selenium chrome selenium_chrome selenium_chrome_headless].each do |tag|
  Around("@#{tag}") do |_scenario, run|
    previous_js_driver = Capybara.javascript_driver

    begin
      Capybara.javascript_driver = :medusa_headless_chrome
      Capybara.current_driver = :medusa_headless_chrome
      run.call
    ensure
      Capybara.javascript_driver = previous_js_driver
      Capybara.use_default_driver
    end
  end
end

# Download scenarios may have both @javascript and
# @selenium_chrome_headless_downloading tags.
# Override javascript_driver so that the download-enabled
# browser is selected.
Around('@selenium_chrome_headless_downloading') do |_scenario, run|
  previous_js_driver = Capybara.javascript_driver

  begin
    Capybara.javascript_driver = :selenium_chrome_headless_downloading
    Capybara.current_driver = :selenium_chrome_headless_downloading
    run.call
  ensure
    Capybara.javascript_driver = previous_js_driver
    Capybara.use_default_driver
  end
end

# Use RackTest for legacy Mechanize-tagged scenarios.
# Individual tests may need adjustment if they relied
# on Mechanize-specific features.
Around('@mechanize') do |_scenario, run|
  begin
    Capybara.current_driver = :rack_test
    run.call
  ensure
    Capybara.use_default_driver
  end
end

# Clean the download directory before download scenarios.
Before('@selenium_chrome_headless_downloading') do
  FileUtils.rm_rf(CAPYBARA_DOWNLOAD_DIR)
  FileUtils.mkdir_p(CAPYBARA_DOWNLOAD_DIR)
end

# Database cleanup.
# Explicitly allow the isolated Docker PostgreSQL test database.
# Preserve DatabaseCleaner's protection against accidental
# cleanup of other remote databases.
DatabaseCleaner.url_allowlist = [
  'postgres://root:medusa@postgres:5432/medusa_test'
]

# RackTest scenarios use transactions.
# JavaScript scenarios use truncation because the browser
# and application may use separate database connections.
DatabaseCleaner.strategy = :transaction
Cucumber::Rails::Database.javascript_strategy = :truncation

# Existing JSON step helper.
def last_json
  page.source
end

# Preserve existing database seed helper.
def ensure_db_is_seeded
  load Rails.root.join('db', 'seeds.rb') if StaticPage.count.zero?
end

Before do
  ensure_db_is_seeded
end

# Optional HTML debugging.
# Enable using CUCUMBER_DUMP_HTML=1.
if ENV['CUCUMBER_DUMP_HTML'] == '1'
  require_relative 'html_dumper'
  HtmlDumper.instance.activate

  AfterStep do
    begin
      HtmlDumper.instance.dump(page)
    rescue StandardError => e
      warn "Problem dumping HTML: #{e}"
    end
  end
end