# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Workflow::AccrualJob, type: :model do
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
      state: initial_state
    )
  end

  let(:initial_state) { 'admin_approval' }

  let(:source_uuid) do
    '11111111-1111-1111-1111-111111111111'
  end

  let(:destination_uuid) do
    '22222222-2222-2222-2222-222222222222'
  end

  let(:source_endpoint) do
    {
      uuid: source_uuid,
      path: '/staging-1'
    }
  end

  let(:target_endpoint) do
    {
      uuid: destination_uuid,
      path: '/preservation'
    }
  end

  let(:storage_root) do
    double('Destination storage', exist?: false)
  end

  let(:globus_headers) do
    {
      'Authorization' => 'Bearer test-token',
      'Content-Type' => 'application/json'
    }
  end

  before do
    raise 'Globus specs must use test environment' unless Rails.env.test?

    accrual_job

    # Simulate access to configured Globus endpoints.
    # Do not contact external Globus services.
    allow(accrual_job)
      .to receive(:use_globus_transfer)
      .and_return(true)

    allow(accrual_job)
      .to receive(:staging_globus_endpoint)
      .and_return(source_endpoint)

    allow(StorageManager.instance)
      .to receive(:globus_endpoint_at)
      .with('main_storage')
      .and_return(target_endpoint)

    allow(GlobusToken)
      .to receive(:instance)
      .and_return(
        double('Globus token', bearer_token: 'test-token')
      )

    # Prevent unexpected requests from contacting real services.
    allow(HTTParty)
      .to receive(:get)
      .and_raise('Unexpected external HTTP GET request')

    allow(HTTParty)
      .to receive(:post)
      .and_raise('Unexpected external HTTP POST request')
  end

  # Create a real accrual key in the test database.
  def create_accrual_key(name:, copy_requested: false)
    accrual_job.workflow_accrual_keys.create!(
      key: name,
      copy_requested: copy_requested
    )
  end

  # Create a persisted Globus transfer associated with an accrual key.
  def create_transfer(accrual_key, state:)
    Workflow::GlobusTransfer.create!(
      workflow_accrual_key: accrual_key,
      source_uuid: source_uuid,
      destination_uuid: destination_uuid,
      source_path: "/staging-1/test-accrual/#{accrual_key.key}",
      destination_path: "/preservation/606/2216/#{accrual_key.key}",
      recursive: false,
      state: state,
      request_id: "request-#{accrual_key.id}",
      task_id: "task-#{accrual_key.id}",
      task_link: "task/#{accrual_key.id}"
    )
  end

  def create_failed_copy(name)
    accrual_key = create_accrual_key(
      name: name,
      copy_requested: false
    )

    accrual_key.update!(
      error: 'FAILED: simulated transfer failure'
    )

    transfer = create_transfer(
      accrual_key,
      state: 'FAILED'
    )

    [accrual_key, transfer]
  end

  def mock_globus_status(transfer, status)
    response = double(
      'Globus status response',
      code: 200,
      body: { status: status }.to_json
    )

    allow(HTTParty)
      .to receive(:get)
      .with(
        "#{Workflow::GlobusTransfer::API_BASE}/task/#{transfer.task_id}",
        { headers: globus_headers }
      )
      .and_return(response)
  end

  def mock_globus_cancellation(transfer, code:)
    response = double(
      'Globus cancellation response',
      code: code,
      message: code == 200 ? 'OK' : 'Server error'
    )

    allow(HTTParty)
      .to receive(:post)
      .with(
        "#{Workflow::GlobusTransfer::API_BASE}/task/#{transfer.task_id}/cancel",
        { headers: globus_headers }
      )
      .and_return(response)
  end

  def expect_no_deposit_completed_event
    expect(
      destination_root.events.where(key: 'deposit_completed')
    ).not_to exist
  end

  # ------------------------------------------------------------
  # Administrative approval
  # ------------------------------------------------------------

  describe '#approve_and_proceed' do
    it 'queues Globus copying after administrator approval' do
      expect {
        accrual_job.approve_and_proceed
      }.to change(Delayed::Job, :count).by(1)

      expect(accrual_job.reload.state)
        .to eq('send_copy_messages')

      expect(accrual_job.copy_start_time)
        .to be_present
    end
  end

  # ------------------------------------------------------------
  # Creating Globus transfer requests
  # ------------------------------------------------------------

  describe '#perform_send_copy_messages' do
    let(:initial_state) { 'send_copy_messages' }

    before do
      allow(StorageManager.instance)
        .to receive(:main_root)
        .and_return(storage_root)
    end

    it 'creates a nonrecursive Globus transfer for an individual file' do
      accrual_key = create_accrual_key(
        name: 'document.txt'
      )

      allow(accrual_job)
        .to receive(:staging_path_is_directory?)
        .with('document.txt')
        .and_return(false)

      expect {
        accrual_job.perform_send_copy_messages
      }.to change(Workflow::GlobusTransfer, :count).by(1)

      transfer = accrual_key.reload.workflow_globus_transfer

      expect(transfer).to be_present
      expect(transfer.source_uuid).to eq(source_uuid)
      expect(transfer.destination_uuid).to eq(destination_uuid)

      expect(transfer.source_path)
        .to eq('/staging-1/test-accrual/document.txt')

      expect(transfer.destination_path)
        .to eq(
          "/preservation/#{destination_root.relative_path}/document.txt"
        )

      expect(transfer.recursive).to eq(false)

      expect(accrual_job.reload.state)
        .to eq('await_copy_messages')
    end

    it 'creates a recursive Globus transfer for a directory' do
      accrual_key = create_accrual_key(
        name: 'audio_package'
      )

      allow(accrual_job)
        .to receive(:staging_path_is_directory?)
        .with('audio_package')
        .and_return(true)

      expect {
        accrual_job.perform_send_copy_messages
      }.to change(Workflow::GlobusTransfer, :count).by(1)

      transfer = accrual_key.reload.workflow_globus_transfer

      expect(transfer.source_path)
        .to eq('/staging-1/test-accrual/audio_package')

      expect(transfer.destination_path)
        .to eq(
          "/preservation/#{destination_root.relative_path}/audio_package"
        )

      expect(transfer.recursive).to eq(true)

      expect(accrual_job.reload.state)
        .to eq('await_copy_messages')
    end
  end

  # ------------------------------------------------------------
  # Waiting for Globus transfers to complete
  # ------------------------------------------------------------

  describe '#perform_await_copy_messages' do
    let(:initial_state) { 'await_copy_messages' }

    context 'when all transfers have succeeded' do
      it 'removes completed transfer records and advances to assessment' do
        accrual_key = create_accrual_key(
          name: 'document.txt',
          copy_requested: true
        )

        transfer = create_transfer(
          accrual_key,
          state: 'SUCCEEDED'
        )

        key_id = accrual_key.id
        transfer_id = transfer.id

        expect {
          accrual_job.perform_await_copy_messages
        }.to change(Delayed::Job, :count).by(1)

        expect(accrual_job.reload.state)
          .to eq('assessing')

        expect(
          Workflow::AccrualKey.exists?(key_id)
        ).to eq(false)

        expect(
          Workflow::GlobusTransfer.exists?(transfer_id)
        ).to eq(false)

        expect(
          destination_root.events.where(
            key: 'deposit_completed'
          )
        ).to exist
      end
    end

    context 'when a transfer is still active' do
      it 'keeps the accrual waiting and schedules another check' do
        accrual_key = create_accrual_key(
          name: 'document.txt',
          copy_requested: true
        )

        transfer = create_transfer(
          accrual_key,
          state: 'ACTIVE'
        )

        expect {
          accrual_job.perform_await_copy_messages
        }.to change(Delayed::Job, :count).by(1)

        expect(accrual_job.reload.state)
          .to eq('await_copy_messages')

        expect(accrual_key.reload.copy_requested)
          .to eq(true)

        expect(transfer.reload.state)
          .to eq('ACTIVE')

        next_job = Delayed::Job.order(id: :desc).first

        expect(next_job.run_at)
          .to be_within(5.seconds).of(30.minutes.from_now)

        expect_no_deposit_completed_event
      end
    end

    context 'when a transfer has been submitted but is not complete' do
      it 'does not advance to assessment while the transfer is SENT' do
        accrual_key = create_accrual_key(
          name: 'document.txt',
          copy_requested: true
        )

        create_transfer(
          accrual_key,
          state: 'SENT'
        )

        expect {
          accrual_job.perform_await_copy_messages
        }.to change(Delayed::Job, :count).by(1)

        expect(accrual_job.reload.state)
          .to eq('await_copy_messages')

        expect(accrual_key.reload.copy_requested)
          .to eq(true)

        expect_no_deposit_completed_event
      end
    end

    context 'when multiple transfers have mixed completion states' do
      it 'waits until every transfer has succeeded' do
        completed_key = create_accrual_key(
          name: 'completed.txt',
          copy_requested: true
        )

        active_key = create_accrual_key(
          name: 'pending.txt',
          copy_requested: true
        )

        create_transfer(
          completed_key,
          state: 'SUCCEEDED'
        )

        active_transfer = create_transfer(
          active_key,
          state: 'ACTIVE'
        )

        accrual_job.perform_await_copy_messages

        expect(accrual_job.reload.state)
          .to eq('await_copy_messages')

        expect(
          Workflow::AccrualKey.exists?(completed_key.id)
        ).to eq(false)

        expect(
          Workflow::AccrualKey.exists?(active_key.id)
        ).to eq(true)

        expect_no_deposit_completed_event

        # Simulate the remaining transfer completing.
        active_transfer.update!(state: 'SUCCEEDED')

        accrual_job.perform_await_copy_messages

        expect(accrual_job.reload.state)
          .to eq('assessing')

        expect(
          accrual_job.workflow_accrual_keys.count
        ).to eq(0)

        expect(
          destination_root.events.where(
            key: 'deposit_completed'
          )
        ).to exist
      end
    end

    %w[FAILED INACTIVE].each do |failed_state|
      context "when a transfer is #{failed_state}" do
        it 'records the error and prevents assessment from starting' do
          accrual_key = create_accrual_key(
            name: 'document.txt',
            copy_requested: true
          )

          transfer = create_transfer(
            accrual_key,
            state: failed_state
          )

          mock_globus_status(transfer, failed_state)

          expect {
            accrual_job.perform_await_copy_messages
          }.to raise_error(
            RuntimeError,
            /keys with copying errors/
          )

          expect(accrual_job.reload.state)
            .to eq('await_copy_messages')

          expect(accrual_key.reload.copy_requested)
            .to eq(false)

          expect(accrual_key.error)
            .to include(failed_state)

          expect_no_deposit_completed_event
        end
      end
    end
  end

  # ------------------------------------------------------------
  # Retrying failed Globus transfers
  # ------------------------------------------------------------

  describe '#retry_failed_copies' do
    let(:initial_state) { 'await_copy_messages' }

    before do
      allow(StorageManager.instance)
        .to receive(:main_root)
        .and_return(storage_root)

      allow(accrual_job)
        .to receive(:staging_path_is_directory?)
        .and_return(false)
    end

    it 'clears the failed copy request and requeues the Globus workflow' do
      accrual_key, transfer = create_failed_copy(
        'document.txt'
      )

      mock_globus_cancellation(transfer, code: 200)

      accrual_job.retry_failed_copies

      expect(accrual_job.reload.state)
        .to eq('send_copy_messages')

      expect(accrual_key.reload.error)
        .to be_nil

      expect(accrual_key.copy_requested)
        .to eq(false)

      expect(transfer.reload.task_id)
        .to be_nil

      expect(transfer.request_id)
        .to be_nil

      expect(transfer.task_link)
        .to be_nil

      expect(accrual_job.delayed_jobs)
        .not_to be_empty
    end

    # Regression test:
    # Retrying a failed transfer must not create another Globus
    # transfer record for the same accrual key.
    it 'does not create duplicate transfer records when retrying a failed copy' do
      accrual_key, transfer = create_failed_copy(
        'document.txt'
      )

      mock_globus_cancellation(transfer, code: 200)

      accrual_job.retry_failed_copies

      expect(accrual_job.reload.state)
        .to eq('send_copy_messages')

      accrual_job.perform_send_copy_messages

      transfers = Workflow::GlobusTransfer.where(
        workflow_accrual_key_id: accrual_key.id
      )

      expect(transfers.count).to eq(1)

      pending_transfer = transfers.first

      expect(pending_transfer.state).to be_nil
      expect(pending_transfer.task_id).to be_nil
      expect(pending_transfer.request_id).to be_nil

      expect(accrual_key.reload.error)
        .to be_nil

      expect(accrual_key.copy_requested)
        .to eq(false)

      expect(accrual_job.reload.state)
        .to eq('await_copy_messages')

      expect_no_deposit_completed_event
    end

    # Regression test:
    # A failed cancellation must not silently clear the copying
    # error or discard information about the original transfer.
    it 'preserves the copying error when Globus cancellation fails' do
      accrual_key, transfer = create_failed_copy(
        'document.txt'
      )

      original_error = accrual_key.error
      original_task_id = transfer.task_id
      original_request_id = transfer.request_id
      original_task_link = transfer.task_link

      mock_globus_cancellation(transfer, code: 500)

      expect {
        accrual_job.retry_failed_copies
      }.to raise_error(
        RuntimeError,
        /cancel/i
      )

      expect(accrual_job.reload.state)
        .to eq('await_copy_messages')

      expect(accrual_key.reload.error)
        .to eq(original_error)

      expect(accrual_key.copy_requested)
        .to eq(false)

      expect(transfer.reload.task_id)
        .to eq(original_task_id)

      expect(transfer.request_id)
        .to eq(original_request_id)

      expect(transfer.task_link)
        .to eq(original_task_link)

      expect(transfer.state)
        .to eq('FAILED')

      expect_no_deposit_completed_event
    end

    # Regression test:
    # Retrying failed files must not cancel or resubmit
    # transfers that have already completed successfully.
    it 'does not resubmit successful transfers when retrying failed transfers' do
      completed_key = create_accrual_key(
        name: 'completed.txt',
        copy_requested: true
      )

      completed_transfer = create_transfer(
        completed_key,
        state: 'SUCCEEDED'
      )

      failed_key, failed_transfer = create_failed_copy(
        'failed.txt'
      )

      completed_task_id = completed_transfer.task_id

      mock_globus_cancellation(
        failed_transfer,
        code: 200
      )

      accrual_job.retry_failed_copies
      accrual_job.perform_send_copy_messages

      expect(completed_transfer.reload.state)
        .to eq('SUCCEEDED')

      expect(completed_transfer.task_id)
        .to eq(completed_task_id)

      expect(completed_key.reload.copy_requested)
        .to eq(true)

      expect(
        Workflow::GlobusTransfer.where(
          workflow_accrual_key_id: completed_key.id
        ).count
      ).to eq(1)

      expect(failed_key.reload.error)
        .to be_nil

      expect(accrual_job.reload.state)
        .to eq('await_copy_messages')

      expect(HTTParty).not_to have_received(:post).with(
        "#{Workflow::GlobusTransfer::API_BASE}/task/#{completed_task_id}/cancel",
        anything
      )

      expect_no_deposit_completed_event
    end
  end
end