# frozen_string_literal: true

require 'rspec/mocks'
require 'open-uri'
require 'stringio'

World(RSpec::Mocks::ExampleMethods)

# Isolate catalog lookup scenarios from the live Alma service.
#
# Mock only the external API client. The actual Medusa model,
# XML parsing, controller, JavaScript and item creation logic
# remain under test.

Around('@catalog_lookup') do |_scenario, run|
  raise 'Alma mocks must run in the test environment' unless Rails.env.test?

  RSpec::Mocks.with_temporary_scope do
    alma_api = BarcodeLookup.class_variable_get(:@@alma_api)

    fixture_path = Rails.root.join(
      'features',
      'fixtures',
      'alma_barcode_lookup.xml'
    )

    response = Struct.new(:body).new(
      File.read(fixture_path)
    )

    # Successful catalog lookup.
    allow(alma_api).to receive(:get).with(
      '/almaws/v1/items',
      {
        item_barcode: '30112017234789',
        view: 'label'
      }
    ).and_return(response)

    # Unsuccessful catalog lookup.
    allow(alma_api).to receive(:get).with(
      '/almaws/v1/items',
      {
        item_barcode: '30112017234788',
        view: 'label'
      }
    ).and_raise(
      OpenURI::HTTPError.new(
        '404 Not Found',
        StringIO.new('')
      )
    )

    run.call
  end
end
