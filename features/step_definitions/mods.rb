# frozen_string_literal: true

# Validate MODS documents using locally stored XML schemas.
# Network access remains disabled for secure and reliable testing.

Then /^I should see a valid MODS document$/ do
  doc = Nokogiri::XML(page.source) do |config|
    config.strict.nonet
  end

  schema_path = Rails.root.join('schemas', 'mods.xsd')

  # Load the schema with its absolute file location.
  # This allows Nokogiri to resolve xml.xsd and xlink.xsd
  # relative to the schemas directory.
  schema_doc = Nokogiri::XML(
    File.read(schema_path),
    schema_path.to_s
  ) do |config|
    config.strict.nonet
  end

  schema = Nokogiri::XML::Schema.from_document(schema_doc)

  errors = schema.validate(doc)

  expect(errors).to be_empty, errors.map(&:message).join("\n")
end

# Verify that the generated MODS document contains
# the expected collection metadata.
Then /^I should see MODS fields by css:$/ do |table|
  doc = Nokogiri::XML(page.source) do |config|
    config.strict.nonet
  end

  table.raw.each do |row|
    selector = row.first
    text = row.last

    nodes = doc.css("mods #{selector}", doc.namespaces)

    expect(nodes.any? { |node| node.text == text }).to be(true),
      "Expected MODS field #{selector} to contain #{text.inspect}"
  end
end