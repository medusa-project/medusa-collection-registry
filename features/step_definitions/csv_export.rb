# frozen_string_literal: true

# File download and CSV export verification.
# Medusa Collection Registry - Rails 8.1 / Ruby 3.4.

require 'fileutils'
require 'csv'
require 'timeout'

# Wait for Chromium to finish downloading the requested file.
#
# Chromium may create an empty destination file before completing
# the download. Waiting only for File.exist? can therefore cause
# intermittent test failures.
#
# Require a non-empty file and ensure no temporary Chromium
# download files remain in the isolated download directory.

def wait_for_completed_download(file_name)
  file_path = File.join(CAPYBARA_DOWNLOAD_DIR, file_name)

  Timeout.timeout(30) do
    loop do
      file_ready = File.file?(file_path) &&
                   File.size?(file_path)

      downloads_in_progress = Dir.glob(
        File.join(CAPYBARA_DOWNLOAD_DIR, '*.crdownload')
      ).any?

      break if file_ready && !downloads_in_progress

      sleep 0.1
    end
  end

  file_path
rescue Timeout::Error
  raise "Download did not complete within 30 seconds: #{file_name}"
end

# Verify file response headers and contents using RackTest.

Then(/^I should receive a file '([^']*)' of type '([^']*)' matching:$/) do |file_name, mime_type, table|
  content_type = page.response_headers['Content-Type']
  content_disposition = page.response_headers['Content-Disposition']

  expect(content_type).to eq(mime_type)
  expect(content_disposition).to include(file_name)

  table.headers.each do |header|
    expect(page).to have_content(header)
  end
end

# Verify file response headers using a compatible driver.

Then(/^I should receive a file '([^']*)' of type '([^']*)'$/) do |file_name, mime_type|
  expect(
    page.response_headers['Content-Type']
  ).to eq(mime_type)

  expect(
    page.response_headers['Content-Disposition']
  ).to include(file_name)
end

# Verify that Selenium has downloaded the expected file.

Then(/^I should have downloaded a file '([^']*)' of type '([^']*)'$/) do |file_name, _mime_type|
  file_path = wait_for_completed_download(file_name)

  expect(File.file?(file_path)).to be_truthy
  expect(File.size(file_path)).to be > 0
end

# Verify the actual CSV downloaded by Selenium.
#
# Wait for the download to complete before parsing the CSV.
# Preserve leading zeros in item identifiers by treating
# CSV values as strings rather than converting them to integers.

Then(/^I should have downloaded a CSV file '([^']*)' matching:$/) do |file_name, table|
  file_path = wait_for_completed_download(file_name)

  expect(File.file?(file_path)).to be_truthy
  expect(File.size(file_path)).to be > 0

  rows = CSV.read(
    file_path,
    encoding: 'bom|utf-8'
  )

  expect(rows).not_to be_empty

  values = rows.flatten.compact

  table.headers.each do |expected_value|
    expect(values).to include(expected_value)
  end
end