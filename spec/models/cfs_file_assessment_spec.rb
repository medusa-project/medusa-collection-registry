# frozen_string_literal: true

require 'rails_helper'
require 'digest'
require 'nokogiri'

RSpec.describe CfsFile, type: :model do
  describe 'FITS assessment and preservation integrity' do
    let(:fixture_path) do
      Rails.root.join('features', 'fixtures', 'grass.jpg')
    end

    let(:expected_size) { File.size(fixture_path) }

    let(:expected_checksum) do
      Digest::MD5.file(fixture_path).hexdigest
    end

    let(:expected_content_type) { 'image/jpeg' }
    let(:original_checksum) { 'a' * 32 }

    let(:cfs_file) { create(:cfs_file) }

    # The existing FITS fixture describes a different JPEG.
    # Preserve its XML structure but use the actual size and
    # checksum of grass.jpg for this representative response.
    let(:fits_xml) do
      fixture = Rails.root.join(
        'features',
        'fixtures',
        'fits.xml'
      )

      doc = Nokogiri::XML(File.read(fixture))

      size_node = doc.at_xpath(
        "/*[local-name()='fits']" \
        "/*[local-name()='fileinfo']" \
        "/*[local-name()='size']"
      )

      checksum_node = doc.at_xpath(
        "/*[local-name()='fits']" \
        "/*[local-name()='fileinfo']" \
        "/*[local-name()='md5checksum']"
      )

      identity_node = doc.at_xpath(
        "/*[local-name()='fits']" \
        "/*[local-name()='identification']" \
        "/*[local-name()='identity']"
      )

      size_node.content = expected_size.to_s
      checksum_node.content = expected_checksum
      identity_node['mimetype'] = expected_content_type

      doc.to_xml
    end

    before do
      raise 'Assessment specs must use the test environment' unless Rails.env.test?

      # Start with a file that has not yet been assessed.
      cfs_file.fits_result.remove_serialized_xml

      cfs_file.update!(
        size: nil,
        md5_sum: nil,
        content_type_name: nil,
        fixity_check_time: nil,
        fixity_check_status: nil,
        fits_serialized: false
      )
    end

    after do
      # Remove only the FITS XML belonging to this test record.
      cfs_file.fits_result.remove_serialized_xml
    end

    # Process representative FITS XML using the actual
    # CfsFile metadata update implementation.
    #
    # Reload through a fresh model instance so FitsResult
    # accurately detects whether serialized FITS already exists.
    def process_fits(file, xml)
      assessed_file = CfsFile.find(file.id)

      assessed_file.fits_result.xml = xml
      assessed_file.update_fields_from_fits
      assessed_file.reload
    end

    context 'when a file receives its initial FITS assessment' do
      it 'persists size, checksum and content type' do
        assessed_file = process_fits(cfs_file, fits_xml)

        expect(assessed_file.size).to eq(expected_size)
        expect(assessed_file.md5_sum).to eq(expected_checksum)
        expect(assessed_file.content_type_name).to eq(
          expected_content_type
        )

        expect(assessed_file.fits_serialized).to eq(true)
        expect(assessed_file.fixity_check_status).to eq('ok')
        expect(assessed_file.fixity_check_time).to be_present
        expect(assessed_file.red_flags.count).to eq(0)
      end

      it 'stores the FITS XML using the current storage implementation' do
        process_fits(cfs_file, fits_xml)

        assessed_file = CfsFile.find(cfs_file.id)

        expect(assessed_file.fits_result.serialized?).to eq(true)
        expect(assessed_file.fits_xml).to eq(fits_xml)
      end

      it 'corrects the initial content type without a false red flag' do
        cfs_file.update!(content_type_name: 'text/plain')

        assessed_file = process_fits(cfs_file, fits_xml)

        expect(assessed_file.content_type_name).to eq(
          expected_content_type
        )

        expect(assessed_file.red_flags.count).to eq(0)
      end
    end

    context 'when the recorded file size differs from FITS' do
      it 'creates a size red flag and updates the recorded size' do
        cfs_file.update!(size: 100)

        assessed_file = process_fits(cfs_file, fits_xml)

        expect(assessed_file.size).to eq(expected_size)
        expect(assessed_file.red_flags.count).to eq(1)

        expect(
          assessed_file.red_flags.pluck(:message)
        ).to include(a_string_matching(/Size changed/i))
      end
    end

    context 'when the recorded checksum differs from FITS' do
      it 'creates a red flag and marks fixity as bad' do
        cfs_file.update!(md5_sum: original_checksum)

        assessed_file = process_fits(cfs_file, fits_xml)

        expect(assessed_file.fixity_check_status).to eq('bad')
        expect(assessed_file.fixity_check_time).to be_present
        expect(assessed_file.red_flags.count).to eq(1)

        expect(
          assessed_file.red_flags.pluck(:message)
        ).to include(a_string_matching(/Md5 Sum changed/i))
      end

      it 'preserves the existing trusted checksum' do
        cfs_file.update!(md5_sum: original_checksum)

        assessed_file = process_fits(cfs_file, fits_xml)

        expect(assessed_file.md5_sum).to eq(original_checksum)
        expect(assessed_file.md5_sum).not_to eq(expected_checksum)
      end
    end

    context 'when FITS has previously been generated' do
      before do
        # Establish an existing serialized assessment before
        # processing the next representative FITS result.
        cfs_file.fits_result.xml = '<fits/>'
      end

      it 'flags an unexpected content type change' do
        cfs_file.update!(
          content_type_name: 'text/plain',
          size: expected_size,
          md5_sum: expected_checksum
        )

        assessed_file = process_fits(cfs_file, fits_xml)

        expect(assessed_file.content_type_name).to eq(
          expected_content_type
        )

        expect(assessed_file.red_flags.count).to eq(1)

        expect(
          assessed_file.red_flags.pluck(:message)
        ).to include(a_string_matching(/Content Type changed/i))
      end

      it 'flags simultaneous size, checksum and content type changes' do
        cfs_file.update!(
          size: 100,
          md5_sum: original_checksum,
          content_type_name: 'text/plain'
        )

        assessed_file = process_fits(cfs_file, fits_xml)

        expect(assessed_file.red_flags.count).to eq(3)

        expect(
          assessed_file.red_flags.pluck(:message)
        ).to include(
          a_string_matching(/Size changed/i),
          a_string_matching(/Md5 Sum changed/i),
          a_string_matching(/Content Type changed/i)
        )

        expect(assessed_file.size).to eq(expected_size)
        expect(assessed_file.md5_sum).to eq(original_checksum)
        expect(assessed_file.fixity_check_status).to eq('bad')
        expect(assessed_file.content_type_name).to eq(
          expected_content_type
        )
      end
    end
  end
end
