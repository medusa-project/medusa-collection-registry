# frozen_string_literal: true

require 'rails_helper'
require 'nokogiri'

RSpec.describe Assessor::Response, type: :model do
  describe '#handle' do
    let(:cfs_file) { create(:cfs_file) }

    let(:task_element) do
      create(:assessor_task_element, cfs_file: cfs_file)
    end

    let(:original_checksum) { 'a' * 32 }
    let(:new_checksum) { 'b' * 32 }

    let(:fits_xml) do
      File.read(Rails.root.join('features', 'fixtures', 'fits.xml'))
    end

    let(:fits_document) { Nokogiri::XML(fits_xml) }

    let(:fits_size) do
      fits_document.at_xpath(
        "/*[local-name()='fits']" \
        "/*[local-name()='fileinfo']" \
        "/*[local-name()='size']"
      ).text.to_d
    end

    let(:fits_checksum) do
      fits_document.at_xpath(
        "/*[local-name()='fits']" \
        "/*[local-name()='fileinfo']" \
        "/*[local-name()='md5checksum']"
      ).text
    end

    before do
      raise 'Assessor specs must use test environment' unless Rails.env.test?

      allow(Sunspot).to receive(:commit)

      cfs_file.fits_result.remove_serialized_xml

      cfs_file.update!(
        size: nil,
        md5_sum: nil,
        content_type_name: nil,
        fits_serialized: false,
        fixity_check_status: nil,
        fixity_check_time: nil
      )
    end

    after do
      cfs_file.fits_result.remove_serialized_xml
    end

    def create_response(task_element, subtask, message)
      create(
        :assessor_response,
        assessor_task_element: task_element,
        subtask: subtask,
        status: 'fetched',
        content: message.to_json
      )
    end

    context 'when handling a checksum response' do
      it 'records the initial checksum' do
        response = create_response(
          task_element,
          'checksum',
          {
            'file_identifier' => cfs_file.id.to_s,
            'type' => 'CHECKSUM',
            'CHECKSUM' => new_checksum
          }
        )

        response.handle

        expect(cfs_file.reload.md5_sum).to eq(new_checksum)
        expect(cfs_file.fixity_check_status).to eq('ok')
        expect(cfs_file.fixity_check_time).to be_present
        expect(response.reload.status).to eq('handled')
      end

      it 'marks matching checksums as valid' do
        cfs_file.update!(md5_sum: original_checksum)

        response = create_response(
          task_element,
          'checksum',
          {
            'file_identifier' => cfs_file.id.to_s,
            'type' => 'CHECKSUM',
            'CHECKSUM' => original_checksum
          }
        )

        response.handle

        expect(cfs_file.reload.md5_sum).to eq(original_checksum)
        expect(cfs_file.fixity_check_status).to eq('ok')
        expect(response.reload.status).to eq('handled')
      end

      it 'detects checksum mismatches without replacing the trusted checksum' do
        cfs_file.update!(md5_sum: original_checksum)

        response = create_response(
          task_element,
          'checksum',
          {
            'file_identifier' => cfs_file.id.to_s,
            'type' => 'CHECKSUM',
            'CHECKSUM' => new_checksum
          }
        )

        response.handle

        expect(cfs_file.reload.md5_sum).to eq(original_checksum)
        expect(cfs_file.fixity_check_status).to eq('bad')
        expect(response.reload.status).to eq('handled')
      end
    end

    context 'when handling a content type response' do
      it 'persists the detected content type' do
        response = create_response(
          task_element,
          'content_type',
          {
            'file_identifier' => cfs_file.id.to_s,
            'type' => 'CONTENT_TYPE',
            'CONTENT_TYPE' => 'image/jpeg'
          }
        )

        response.handle

        expect(cfs_file.reload.content_type_name).to eq('image/jpeg')
        expect(response.reload.status).to eq('handled')
      end

      it 'does not replace a specific content type with octet-stream' do
        cfs_file.update!(content_type_name: 'image/jpeg')

        response = create_response(
          task_element,
          'content_type',
          {
            'file_identifier' => cfs_file.id.to_s,
            'type' => 'CONTENT_TYPE',
            'CONTENT_TYPE' => 'application/octet-stream'
          }
        )

        response.handle

        expect(cfs_file.reload.content_type_name).to eq('image/jpeg')
        expect(response.reload.status).to eq('handled')
      end
    end

    context 'when handling a FITS response' do
      it 'processes the serialized FITS XML and persists metadata' do
        result = cfs_file.fits_result

        result.storage_root.write_string_to(
          result.storage_key,
          fits_xml
        )

        expect(cfs_file.reload.fits_serialized).to eq(false)

        response = create_response(
          task_element,
          'fits',
          {
            'file_identifier' => cfs_file.id.to_s,
            'type' => 'FITS'
          }
        )

        response.handle
        cfs_file.reload

        expect(cfs_file.fits_serialized).to eq(true)
        expect(cfs_file.size).to eq(fits_size)
        expect(cfs_file.md5_sum).to eq(fits_checksum)
        expect(cfs_file.content_type_name).to eq('image/jpeg')
        expect(response.reload.status).to eq('handled')
      end

      it 'does not mark missing FITS XML as serialized' do
        response = create_response(
          task_element,
          'fits',
          {
            'file_identifier' => cfs_file.id.to_s,
            'type' => 'FITS'
          }
        )

        response.handle

        expect(cfs_file.reload.fits_serialized).to eq(false)
        expect(cfs_file.fits_xml).to be_nil
      end
    end

    context 'when the referenced CFS file cannot be found' do
      it 'raises an error rather than successfully handling the response' do
        response = create_response(
          task_element,
          'checksum',
          {
            'file_identifier' => '-1',
            'type' => 'CHECKSUM',
            'CHECKSUM' => new_checksum
          }
        )

        expect { response.handle }.to raise_error(
          StandardError,
          /no CfsFile found for assessor message/
        )

        expect(response.reload.status).not_to eq('handled')
      end
    end
  end
end
