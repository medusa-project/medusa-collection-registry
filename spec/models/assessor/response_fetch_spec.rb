# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Assessor::Response, type: :model do
  describe '.fetch_message' do
    let(:sqs_client) { double('Assessor SQS client') }
    let(:queue_url) { described_class::QUEUE_URL }
    let(:receipt_handle) { 'test-receipt-handle' }

    let(:cfs_file) { create(:cfs_file) }

    let(:task_element) do
      create(:assessor_task_element, cfs_file: cfs_file)
    end

    let(:message_type) { 'CHECKSUM' }
    let(:task_id) { task_element.id }

    let(:message) do
      payload = {
        'file_identifier' => cfs_file.id.to_s,
        'type' => message_type,
        'passthrough' => {
          'medusa_assessor_task' => task_id
        }.to_json
      }

      case message_type
      when 'CHECKSUM'
        payload['CHECKSUM'] = 'a' * 32
      when 'CONTENT_TYPE'
        payload['CONTENT_TYPE'] = 'image/jpeg'
      end

      payload
    end

    let(:message_body) { message.to_json }

    let(:sqs_message) do
      double(
        'SQS message',
        body: message_body,
        receipt_handle: receipt_handle
      )
    end

    let(:messages) { [sqs_message] }

    let(:sqs_response) do
      double(
        'SQS response',
        data: double('SQS response data', messages: messages)
      )
    end

    before do
      raise 'Assessor specs must use test environment' unless Rails.env.test?

      stub_const('Assessor::Response::SQS', sqs_client)

      allow(sqs_client).to receive(:receive_message)
        .with(
          queue_url: queue_url,
          max_number_of_messages: 1
        )
        .and_return(sqs_response)

      allow(sqs_client).to receive(:delete_message)
    end

    context 'when the queue is empty' do
      let(:messages) { [] }

      it 'returns nil without creating an assessment response' do
        expect {
          expect(described_class.fetch_message).to be_nil
        }.not_to change(described_class, :count)

        expect(sqs_client).not_to have_received(:delete_message)
      end
    end

    context 'when a valid assessment message arrives' do
      {
        'CHECKSUM' => 'checksum',
        'CONTENT_TYPE' => 'content_type',
        'FITS' => 'fits'
      }.each do |assessment_type, expected_subtask|

        context "with a #{assessment_type} message" do
          let(:message_type) { assessment_type }

          it "persists a #{assessment_type} response" do
            response = nil

            expect {
              response = described_class.fetch_message
            }.to change(described_class, :count).by(1)

            expect(response).to be_persisted
            expect(response.subtask).to eq(expected_subtask)
            expect(response.status).to eq('fetched')

            expect(response.assessor_task_element_id)
              .to eq(task_element.id)

            expect(JSON.parse(response.content)).to eq(message)

            expect(sqs_client).to have_received(:delete_message)
              .with(
                queue_url: queue_url,
                receipt_handle: receipt_handle
              ).once
          end
        end
      end

      it 'persists the response before acknowledging the SQS message' do
        expect(sqs_client).to receive(:delete_message)
          .with({
            queue_url: queue_url,
            receipt_handle: receipt_handle
          }) do

          response = described_class.find_by!(
            assessor_task_element_id: task_element.id,
            subtask: 'checksum',
            status: 'fetched'
          )

          expect(response).to be_persisted
          expect(JSON.parse(response.content)).to eq(message)
        end

        described_class.fetch_message
      end
    end

    context 'when the referenced Assessor task cannot be found' do
      let(:task_id) { -1 }

      it 'raises an error without prematurely deleting the message' do
        expect {
          described_class.fetch_message
        }.to raise_error(
          StandardError,
          /cannot find task for response/
        )

        expect(sqs_client).not_to have_received(:delete_message)
      end
    end

    context 'when PostgreSQL cannot save the response' do
      it 'does not acknowledge an unpersisted assessment response' do
        allow(described_class).to receive(:create!)
          .and_raise(
            ActiveRecord::RecordInvalid.new(described_class.new)
          )

        expect {
          described_class.fetch_message
        }.to raise_error(ActiveRecord::RecordInvalid)

        expect(sqs_client).not_to have_received(:delete_message)
      end
    end

    context 'when the SQS message contains invalid JSON' do
      let(:message_body) { 'invalid JSON' }

      it 'raises an error without deleting the message' do
        expect {
          described_class.fetch_message
        }.to raise_error(JSON::ParserError)

        expect(sqs_client).not_to have_received(:delete_message)
      end
    end
  end
end
