# frozen_string_literal: true

require 'rails_helper'
require 'json'

RSpec.describe Workflow::GlobusTransfer, type: :model do
  let(:destination_root) do
    create(
      :cfs_directory,
      :with_parent_file_group,
      path: '606/2216'
    ).tap do |directory|
      directory.update!(root_cfs_directory: directory)
    end
  end

  let(:accrual_job) do
    create(
      :workflow_accrual_job,
      cfs_directory: destination_root,
      staging_path: '/staging-1/test-accrual/',
      state: 'await_copy_messages'
    )
  end

  let(:accrual_key) do
    accrual_job.workflow_accrual_keys.create!(
      key: 'document.txt',
      copy_requested: false
    )
  end

  let(:source_uuid) do
    '11111111-1111-1111-1111-111111111111'
  end

  let(:destination_uuid) do
    '22222222-2222-2222-2222-222222222222'
  end

  let(:recursive) { false }

  let(:transfer) do
    described_class.create!(
      workflow_accrual_key: accrual_key,
      source_uuid: source_uuid,
      destination_uuid: destination_uuid,
      source_path: '/staging-1/test-accrual/document.txt',
      destination_path: '/preservation/606/2216/document.txt',
      recursive: recursive
    )
  end

  let(:api_base) { described_class::API_BASE }
  let(:bearer_token) { 'test-globus-token' }

  let(:authorization_headers) do
    {
      'Authorization' => "Bearer #{bearer_token}"
    }
  end

  let(:json_headers) do
    authorization_headers.merge(
      'Content-Type' => 'application/json'
    )
  end

  before do
    raise 'Globus specs must run in test environment' unless Rails.env.test?

    allow(GlobusToken)
      .to receive(:instance)
      .and_return(
        double(
          'Globus token',
          bearer_token: bearer_token
        )
      )

    # Block unexpected external HTTP requests.
    allow(HTTParty)
      .to receive(:get)
      .and_raise('Unexpected external Globus GET request')

    allow(HTTParty)
      .to receive(:post)
      .and_raise('Unexpected external Globus POST request')
  end

  def globus_response(code:, payload: {})
    response = double(
      'Globus API response',
      code: code,
      message: "HTTP #{code}",
      body: payload.to_json
    )

    allow(response).to receive(:[]) do |key|
      payload[key]
    end

    response
  end

  def mock_endpoint_activation
    [source_uuid, destination_uuid].each do |uuid|
      allow(HTTParty)
        .to receive(:post)
        .with(
          "#{api_base}/endpoint/#{uuid}/autoactivate",
          { headers: authorization_headers }
        )
        .and_return(
          globus_response(code: 200)
        )
    end
  end

  def mock_submission_id
    allow(HTTParty)
      .to receive(:get)
      .with(
        "#{api_base}/submission_id",
        { headers: json_headers }
      )
      .and_return(
        globus_response(
          code: 200,
          payload: {
            'value' => 'test-submission-id'
          }
        )
      )
  end

  def mock_successful_submission(code: 202)
    mock_endpoint_activation
    mock_submission_id

    allow(HTTParty)
      .to receive(:post)
      .with(
        "#{api_base}/transfer",
        hash_including(
          headers: json_headers
        )
      ) do |_url, options|

        payload = JSON.parse(options.fetch(:body))

        expect(payload['DATA_TYPE']).to eq('transfer')

        expect(payload['submission_id'])
          .to eq('test-submission-id')

        expect(payload['source_endpoint'])
          .to eq(source_uuid)

        expect(payload['destination_endpoint'])
          .to eq(destination_uuid)

        expect(payload['label'])
          .to eq("workflow_accrual_key#{accrual_key.id}")

        expect(payload['preserve_timestamp']).to eq(true)

        expect(payload.fetch('DATA').length).to eq(1)

        item = payload.fetch('DATA').first

        expect(item['source_path'])
          .to eq(transfer.source_path)

        expect(item['destination_path'])
          .to eq(transfer.destination_path)

        expect(item['recursive'])
          .to eq(recursive)

        expect(item['DATA_TYPE'])
          .to eq('transfer_item')

        globus_response(
          code: code,
          payload: {
            'request_id' => 'test-request-id',
            'task_id' => 'test-task-id',
            'task_link' => {
              'href' => 'task/test-task-id'
            }
          }
        )
      end
  end

  def mark_transfer_submitted!
    transfer.update!(
      state: 'SENT',
      request_id: 'test-request-id',
      task_id: 'test-task-id',
      task_link: 'task/test-task-id'
    )

    accrual_key.update!(
      copy_requested: true
    )
  end

  def mock_status_response(code:, status: nil)
    allow(HTTParty)
      .to receive(:get)
      .with(
        "#{api_base}/task/#{transfer.task_id}",
        { headers: json_headers }
      )
      .and_return(
        globus_response(
          code: code,
          payload: { 'status' => status }
        )
      )
  end

  def mock_cancel_response(code:)
    allow(HTTParty)
      .to receive(:post)
      .with(
        "#{api_base}/task/#{transfer.task_id}/cancel",
        { headers: json_headers }
      )
      .and_return(
        globus_response(code: code)
      )
  end

  describe '#submit' do
    it 'submits a file transfer with correct paths and timestamp preservation' do
      mock_successful_submission

      expect(transfer.submit).to eq(true)

      expect(transfer.request_id)
        .to eq('test-request-id')

      expect(transfer.task_id)
        .to eq('test-task-id')

      expect(transfer.task_link)
        .to eq('task/test-task-id')

      expect(HTTParty)
        .to have_received(:post)
        .with(
          "#{api_base}/transfer",
          hash_including(headers: json_headers)
        ).once
    end

    context 'when transferring a directory' do
      let(:recursive) { true }

      it 'requests a recursive transfer' do
        mock_successful_submission

        expect(transfer.submit).to eq(true)
        expect(transfer.recursive).to eq(true)
      end
    end

    it 'accepts a successful HTTP 200 submission response' do
      mock_successful_submission(code: 200)

      expect(transfer.submit).to eq(true)
    end

    context 'when credentials are missing' do
      let(:bearer_token) { nil }

      it 'does not submit a transfer without a bearer token' do
        expect(transfer.submit).to eq(false)

        expect(HTTParty).not_to have_received(:post)
        expect(HTTParty).not_to have_received(:get)
      end
    end

    [409, 500].each do |response_code|
      context "when Globus returns HTTP #{response_code}" do
        it 'does not treat a rejected transfer as successful' do
          mock_endpoint_activation
          mock_submission_id

          allow(HTTParty)
            .to receive(:post)
            .with(
              "#{api_base}/transfer",
              hash_including(headers: json_headers)
            )
            .and_return(
              globus_response(code: response_code)
            )

          expect(transfer.submit).to eq(false)
          expect(transfer.task_id).to be_nil
          expect(transfer.request_id).to be_nil
        end
      end
    end
  end

  describe '#process' do
    it 'persists a submitted transfer and marks the accrual key as requested' do
      mock_successful_submission

      expect(transfer.process).to eq(true)

      expect(transfer.reload.state).to eq('SENT')

      expect(transfer.task_id)
        .to eq('test-task-id')

      expect(transfer.request_id)
        .to eq('test-request-id')

      expect(accrual_key.reload.copy_requested)
        .to eq(true)
    end

    it 'does not mark an unsuccessful submission as requested' do
      allow(transfer)
        .to receive(:submit)
        .and_return(false)

      expect(transfer.process).to eq(false)

      expect(transfer.reload.state).to be_nil

      expect(accrual_key.reload.copy_requested)
        .to eq(false)
    end

    it 'updates the persisted state of an existing transfer' do
      mark_transfer_submitted!

      mock_status_response(
        code: 200,
        status: 'SUCCEEDED'
      )

      expect(transfer.process).to eq(true)

      expect(transfer.reload.state)
        .to eq('SUCCEEDED')
    end

    it 'does not unnecessarily check an already successful transfer' do
      mark_transfer_submitted!

      transfer.update!(state: 'SUCCEEDED')

      expect(transfer.process).to eq(true)

      expect(HTTParty).not_to have_received(:get)

      expect(transfer.reload.state)
        .to eq('SUCCEEDED')
    end
  end

  describe '#status' do
    before do
      mark_transfer_submitted!
    end

    %w[ACTIVE SUCCEEDED FAILED INACTIVE].each do |status|
      it "returns #{status} from a successful API response" do
        mock_status_response(
          code: 200,
          status: status
        )

        expect(transfer.status).to eq(status)
      end
    end

    it 'treats HTTP 409 as an active transfer' do
      mock_status_response(code: 409)

      expect(transfer.status).to eq('ACTIVE')
    end

    it 'returns ERROR for an unexpected API response' do
      mock_status_response(code: 500)

      expect(transfer.status).to eq('ERROR')
    end

    it 'returns ERROR when the status request fails' do
      allow(HTTParty)
        .to receive(:get)
        .with(
          "#{api_base}/task/#{transfer.task_id}",
          { headers: json_headers }
        )
        .and_raise(
          StandardError,
          'Simulated network failure'
        )

      expect(transfer.status).to eq('ERROR')
    end
  end

  describe '#cancel' do
    before do
      mark_transfer_submitted!
    end

    [200, 404].each do |response_code|
      it "clears persisted transfer identifiers after HTTP #{response_code}" do
        mock_cancel_response(code: response_code)

        expect(transfer.cancel).to eq(true)

        transfer.reload

        expect(transfer.request_id).to be_nil
        expect(transfer.task_id).to be_nil
        expect(transfer.task_link).to be_nil
      end
    end

    it 'preserves transfer identifiers when cancellation fails' do
      mock_cancel_response(code: 500)

      expect(transfer.cancel).to eq(false)

      transfer.reload

      expect(transfer.request_id)
        .to eq('test-request-id')

      expect(transfer.task_id)
        .to eq('test-task-id')

      expect(transfer.task_link)
        .to eq('task/test-task-id')
    end

    it 'does not send a cancellation request without a task identifier' do
      transfer.update!(task_id: nil)

      expect(transfer.cancel)
        .to eq('no task_id present')

      expect(HTTParty).not_to have_received(:post)
    end
  end

  describe '#object_copied?' do
    let(:storage_root) do
      double('Preservation storage')
    end

    before do
      allow(StorageManager.instance)
        .to receive(:main_root)
        .and_return(storage_root)
    end

    it 'checks the destination storage key without its leading slash' do
      expect(storage_root)
        .to receive(:exist?)
        .with('preservation/606/2216/document.txt')
        .and_return(true)

      expect(transfer.object_copied?).to eq(true)
    end

    it 'returns false when the destination object does not exist' do
      expect(storage_root)
        .to receive(:exist?)
        .with('preservation/606/2216/document.txt')
        .and_return(false)

      expect(transfer.object_copied?).to eq(false)
    end
  end
end
