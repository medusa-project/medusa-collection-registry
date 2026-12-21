# frozen_string_literal: true

require 'rails_helper'
require 'securerandom'
require 'digest'

RSpec.describe 'Accrual workflow integration', type: :model do
  let(:test_prefix) do
    "rails8-accrual-#{SecureRandom.hex(8)}"
  end

  let(:staging_root) do
    StorageManager.instance.accrual_roots.at('staging-1')
  end

  let(:main_root) do
    StorageManager.instance.main_root
  end

  let(:staging_path) do
    "/staging-1/#{test_prefix}/"
  end

  let(:existing_content) { 'Existing preservation content' }

  let(:new_files) do
    {
      'metadata.csv' => "id,title\n1,Test collection\n",
      'document.txt' => 'New preservation content'
    }
  end

  let(:requester) { create(:user) }
  let(:file_group) { create(:bit_level_file_group) }
  let(:worker) { Delayed::Worker.new }

  let(:email_delivery) do
    double('Accrual email', deliver_now: true)
  end

  before do
    raise 'Integration test must use test environment' unless Rails.env.test?

    expect(staging_root).not_to be_nil

    configure_copying
    configure_external_services
    prepare_storage
    prepare_destination
  end

  after do
    if Rails.env.test?
      cleanup_fits_results
      cleanup_storage_tree(staging_root)
      cleanup_storage_tree(main_root)
    end
  end

  # ------------------------------------------------------------
  # Test environment configuration
  # ------------------------------------------------------------

  # Configure direct copying for transactional RSpec tests.
  # Preserve the existing application configuration.
  def configure_copying
    accrual_settings = Settings.classes.workflow.accrual_job

    test_accrual_settings = accrual_settings.dup

    test_accrual_settings[:copying_batch_size] = 10
    test_accrual_settings[:copying_parallel_threads] = 0

    allow(Settings.classes.workflow)
      .to receive(:accrual_job)
      .and_return(test_accrual_settings)
  end

  # Prevent external Assessor queue access and email delivery.
  #
  # Storage, database records, validators and Delayed Jobs
  # remain real.
  def configure_external_services
    allow(Assessor::Response)
      .to receive(:fetch_message)
      .and_return(nil)

    %i[
      initial_approval
      notify_admin_of_incoming_request
      assessment_done
      done
      validation_failed
      illegal_overwrite
    ].each do |method|
      allow(Workflow::AccrualMailer)
        .to receive(method)
        .and_return(email_delivery)
    end
  end

  # ------------------------------------------------------------
  # Storage and file group preparation
  # ------------------------------------------------------------

  def prepare_storage
    # Historical preservation content.
    main_root.write_string_to(
      "#{test_prefix}/existing.txt",
      existing_content
    )

    # New staged content.
    new_files.each do |name, content|
      staging_root.write_string_to(
        "#{test_prefix}/#{name}",
        content
      )
    end
  end

  # Associate a real CFS directory with a bit-level file group.
  # Complete the initial assessment of historical content.
  def prepare_destination
    @destination = create(
      :cfs_directory,
      path: test_prefix
    )

    file_group.cfs_directory = @destination
    file_group.save!

    @destination.reload

    @destination.update!(
      root_cfs_directory: @destination
    )

    run_directory_assessments!

    unless @destination.cfs_files.exists?(name: 'existing.txt')
      @destination.schedule_assessment_job

      run_directory_assessments!
    end

    expect(
      @destination.cfs_files.exists?(name: 'existing.txt')
    ).to eq(true)
  end

  # ------------------------------------------------------------
  # Test cleanup
  # ------------------------------------------------------------

  def cleanup_fits_results
    return unless @destination&.persisted?

    @destination.cfs_files.each do |file|
      file.fits_result.remove_serialized_xml
    end
  end

  # Remove only the uniquely named storage tree created
  # by the current test.
  def cleanup_storage_tree(root)
    return if root.nil?

    if root.subtree_keys(test_prefix).present?
      root.delete_tree(test_prefix)
    end
  rescue MedusaStorage::Error::InvalidDirectory
    nil
  end

  # ------------------------------------------------------------
  # Delayed Job execution helpers
  # ------------------------------------------------------------

  # Execute a persisted Delayed Job through its real worker
  # and normal lifecycle callbacks.
  def run_delayed_job!(delayed_job)
    expect(delayed_job).not_to be_nil

    job_id = delayed_job.id

    success = worker.run(delayed_job)

    expect(success).to eq(true), lambda {
      failed_job = Delayed::Job.find_by(id: job_id)

      "Delayed Job #{job_id} failed:\n" \
        "#{failed_job&.last_error}"
    }
  end

  # Execute assessment jobs belonging only to this test's
  # file group.
  #
  # Bound execution to prevent an infinite loop.
  def run_directory_assessments!
    50.times do
      assessment =
        Job::CfsInitialFileGroupAssessment
          .where(file_group_id: file_group.id)
          .first ||
        Job::CfsInitialDirectoryAssessment
          .where(file_group_id: file_group.id)
          .first

      return unless assessment

      run_delayed_job!(
        assessment.delayed_jobs.first
      )
    end

    raise 'Directory assessment jobs did not finish'
  end

  # Execute an intermediate workflow state.
  #
  # Do not use this helper when the workflow reaches its terminal
  # state because the success callback destroys the workflow.
  def run_workflow_step!(accrual, expected_state)
    run_delayed_job!(
      accrual.delayed_jobs.first
    )

    expect(accrual.reload.state)
      .to eq(expected_state)
  end

  # ------------------------------------------------------------
  # Accrual workflow helpers
  # ------------------------------------------------------------

  def submit_accrual!(
    requested_files: new_files.keys,
    requested_directories: [],
    allow_overwrite: false
  )
    Workflow::AccrualJob.create_for(
      requester,
      @destination,
      staging_path,
      requested_files,
      requested_directories,
      allow_overwrite
    )

    accrual = Workflow::AccrualJob.find_by!(
      cfs_directory_id: @destination.id,
      staging_path: staging_path
    )

    expect(accrual.state)
      .to eq('start')

    expect(accrual.allow_overwrite)
      .to eq(allow_overwrite)

    accrual
  end

  def run_pre_ingest_checks!(accrual)
    run_workflow_step!(
      accrual,
      'check_sync'
    )

    run_workflow_step!(
      accrual,
      'check'
    )

    run_workflow_step!(
      accrual,
      'initial_approval'
    )

    expect(
      accrual.workflow_accrual_conflicts.count
    ).to eq(0)

    expect(
      accrual.workflow_accrual_keys.pluck(:key)
    ).to match_array(new_files.keys)

    expect(
      Workflow::AccrualMailer
    ).to have_received(:initial_approval).once
  end

  def approve_accrual!(accrual)
    # Requester approval.
    accrual.approve_and_proceed

    expect(accrual.reload.state)
      .to eq('admin_approval')

    expect(
      Workflow::AccrualMailer
    ).to have_received(:notify_admin_of_incoming_request).once

    # Administrator approval.
    accrual.approve_and_proceed

    expect(accrual.reload.state)
      .to eq('copying')
  end

  def copy_and_assess!(accrual)
    # Copy staged objects into preservation storage.
    run_workflow_step!(
      accrual,
      'assessing'
    )

    expect(
      accrual.workflow_accrual_keys.count
    ).to eq(0)

    new_files.each do |name, content|
      key = "#{test_prefix}/#{name}"

      expect(main_root.exist?(key))
        .to eq(true)

      expect(
        read_storage_file(main_root, key)
      ).to eq(content)
    end

    verify_existing_content!

    expect(
      @destination.events.where(
        key: 'deposit_completed'
      )
    ).to exist

    # Schedule directory assessments.
    run_workflow_step!(
      accrual,
      'await_assessment'
    )

    expect(accrual.assessment_start_time)
      .to be_present

    expect(accrual.assessment_attempt_count)
      .to eq(1)

    run_directory_assessments!

    # Verify actual stored content and assessed metadata.
    verify_ingested_files!

    expect(
      @destination.cfs_files.reload.pluck(:name)
    ).to match_array(
      new_files.keys + ['existing.txt']
    )

    expect(
      accrual.reload.has_pending_assessments?
    ).to eq(false)

    # Advance to final validation.
    run_workflow_step!(
      accrual,
      'final_validation'
    )

    expect(
      Workflow::AccrualMailer
    ).to have_received(:assessment_done).once
  end

  # ------------------------------------------------------------
  # Preservation verification helpers
  # ------------------------------------------------------------

  def read_storage_file(root, key)
    root.with_input_io(key) do |io|
      io.read
    end
  end

  # Verify actual storage content and persisted assessment
  # metadata for every newly ingested file.
  def verify_ingested_files!
    new_files.each do |name, content|
      key = "#{test_prefix}/#{name}"

      expect(main_root.exist?(key))
        .to eq(true)

      expect(
        read_storage_file(main_root, key)
      ).to eq(content)

      cfs_file = @destination.cfs_files.find_by!(
        name: name
      )

      expect(cfs_file.size)
        .to eq(content.bytesize)

      expect(cfs_file.md5_sum)
        .to eq(Digest::MD5.hexdigest(content))

      expect(cfs_file.fits_serialized)
        .to eq(true)

      expect(cfs_file.content_type_name)
        .to be_present
    end
  end

  # Confirm that historical preservation content is unchanged.
  def verify_existing_content!
    expect(
      read_storage_file(
        main_root,
        "#{test_prefix}/existing.txt"
      )
    ).to eq(existing_content)
  end

  def verify_no_completed_archive!(accrual_id)
    expect(
      ArchivedAccrualJob.where(
        workflow_accrual_job_id: accrual_id,
        state: 'completed'
      )
    ).not_to exist
  end

  # ------------------------------------------------------------
  # Successful end-to-end accrual
  # ------------------------------------------------------------

  it 'completes a full accrual without modifying existing content' do
    # 1. Submit the accrual.
    accrual = submit_accrual!

    accrual_id = accrual.id

    expect(
      accrual.workflow_accrual_files.pluck(:name)
    ).to match_array(new_files.keys)

    # 2. Execute pre-ingest checks.
    run_pre_ingest_checks!(accrual)

    # 3. Requester and administrator approval.
    approve_accrual!(accrual)

    # 4. Copy and assess actual preservation objects.
    copy_and_assess!(accrual)

    # 5. Execute the real final validation services.
    validation_result =
      AccrualValidation::ValidationGate.new(accrual).call

    expect(validation_result.valid).to eq(true),
      validation_result.blocking_failures.join("\n")

    run_workflow_step!(
      accrual,
      'email_done'
    )

    expect(
      Workflow::AccrualMailer
    ).not_to have_received(:validation_failed)

    # 6. Complete and archive the accrual.
    #
    # Workflow::Base#success automatically destroys the
    # workflow when it reaches the end state.

    expect(accrual.reload.state)
      .to eq('email_done')

    queued_job_ids = accrual.delayed_jobs.map(&:id)

    run_delayed_job!(
      accrual.delayed_jobs.first
    )

    # 7. Verify successful archival.
    archive = ArchivedAccrualJob.find_by!(
      workflow_accrual_job_id: accrual_id
    )

    expect(archive.state)
      .to eq('completed')

    expect(archive.file_group_id)
      .to eq(file_group.id)

    expect(archive.cfs_directory_id)
      .to eq(@destination.id)

    expect(archive.user_id)
      .to eq(requester.id)

    expect(archive.staging_path)
      .to eq(staging_path)

    expect(
      Workflow::AccrualMailer
    ).to have_received(:done).once

    expect(
      Workflow::AccrualMailer
    ).not_to have_received(:validation_failed)

    # 8. Verify automatic workflow cleanup.
    expect(
      Workflow::AccrualJob.exists?(accrual_id)
    ).to eq(false)

    expect(
      Delayed::Job.where(id: queued_job_ids)
    ).not_to exist

    expect(
      ArchivedAccrualJob.exists?(archive.id)
    ).to eq(true)

    # 9. Verify preservation integrity after completion.
    #
    # Removing the completed workflow must not remove
    # preservation content or its assessment metadata.
    verify_ingested_files!
    verify_existing_content!
  end

  # ------------------------------------------------------------
  # Unauthorized overwrite protection
  # ------------------------------------------------------------

  it 'rejects unauthorized overwrites without modifying preservation content' do
    existing_file = @destination.cfs_files.find_by!(
      name: 'existing.txt'
    )

    original_checksum = existing_file.md5_sum
    original_size = existing_file.size

    # Stage replacement content for an existing preservation file.
    replacement_content = 'Unauthorized replacement content'

    staging_root.write_string_to(
      "#{test_prefix}/existing.txt",
      replacement_content
    )

    expect(
      read_storage_file(
        staging_root,
        "#{test_prefix}/existing.txt"
      )
    ).to eq(replacement_content)

    # Submit both existing and new files without overwrite permission.
    accrual = submit_accrual!(
      requested_files: new_files.keys + ['existing.txt'],
      allow_overwrite: false
    )

    accrual_id = accrual.id

    expect(accrual.allow_overwrite)
      .to eq(false)

    # Execute the initial workflow states.
    run_workflow_step!(
      accrual,
      'check_sync'
    )

    run_workflow_step!(
      accrual,
      'check'
    )

    # Pre-ingest validation must reject the entire accrual.
    #
    # The workflow is destroyed when the end state is reached,
    # so do not attempt to reload it afterward.
    run_delayed_job!(
      accrual.delayed_jobs.first
    )

    # Confirm the appropriate failure notification.
    expect(
      Workflow::AccrualMailer
    ).to have_received(:illegal_overwrite).once

    expect(
      Workflow::AccrualMailer
    ).not_to have_received(:initial_approval)

    expect(
      Workflow::AccrualMailer
    ).not_to have_received(:done)

    # The rejected workflow must not be marked as completed.
    expect(
      Workflow::AccrualJob.exists?(accrual_id)
    ).to eq(false)

    verify_no_completed_archive!(accrual_id)

    # Existing preservation content must remain unchanged.
    verify_existing_content!

    expect(existing_file.reload.md5_sum)
      .to eq(original_checksum)

    expect(existing_file.size)
      .to eq(original_size)

    # Verify that no new files were partially ingested.
    new_files.each_key do |name|
      expect(
        main_root.exist?("#{test_prefix}/#{name}")
      ).to eq(false)
    end

    # The existing CFS file must remain the only database record.
    expect(
      @destination.cfs_files.reload.pluck(:name)
    ).to match_array(['existing.txt'])

    expect(
      @destination.events.where(
        key: 'deposit_completed'
      )
    ).not_to exist
  end

  # ------------------------------------------------------------
  # End-to-end final validation failure protection
  # ------------------------------------------------------------

  it 'blocks accrual completion when destination storage is missing an expected file' do
    # 1. Submit a normal accrual.
    accrual = submit_accrual!

    accrual_id = accrual.id

    # 2. Execute all pre-ingest checks.
    run_pre_ingest_checks!(accrual)

    # 3. Requester and administrator approval.
    approve_accrual!(accrual)

    # 4. Copy and assess actual preservation content.
    copy_and_assess!(accrual)

    # 5. Confirm that the initially complete accrual is valid.
    initial_result =
      AccrualValidation::ValidationGate.new(accrual).call

    expect(initial_result.valid).to eq(true),
      initial_result.blocking_failures.join("\n")

    # 6. Remove one uniquely scoped test storage object after
    # assessment completion but before final validation.
    missing_file_name = 'document.txt'
    missing_key = "#{test_prefix}/#{missing_file_name}"

    expect(main_root.exist?(missing_key))
      .to eq(true)

    main_root.delete_tree(missing_key)

    expect(main_root.exist?(missing_key))
      .to eq(false)

    # 7. Verify the CFS database still contains the assessed file.
    #
    # This reproduces an inconsistency between preservation
    # storage and PostgreSQL.

    missing_file = @destination.cfs_files.find_by!(
      name: missing_file_name
    )

    expect(missing_file.md5_sum)
      .to be_present

    expect(missing_file.fits_serialized)
      .to eq(true)

    # 8. Execute the actual validation gate.
    validation_result =
      AccrualValidation::ValidationGate.new(accrual).call

    expect(validation_result.valid)
      .to eq(false)

    expect(validation_result.validator_name)
      .to eq('DestinationStorageValidator')

    expect(validation_result.error)
      .to be_nil

    expect(
      validation_result.validator_result.missing_files
    ).to include(missing_file_name)

    expect(
      validation_result.validator_result.expected_file_count
    ).to eq(new_files.count)

    expect(
      validation_result.validator_result.actual_file_count
    ).to eq(new_files.count - 1)

    expect(
      validation_result.blocking_failures
    ).to include(
      'One or more expected top-level files are missing from destination storage.'
    )

    # 9. Verify the actual failure notification receives
    # information about the missing preservation object.
    expect(Workflow::AccrualMailer)
      .to receive(:validation_failed) do |job, result|

      expect(job.id)
        .to eq(accrual_id)

      expect(result.valid)
        .to eq(false)

      expect(result.validator_name)
        .to eq('DestinationStorageValidator')

      expect(
        result.validator_result.missing_files
      ).to include(missing_file_name)

      email_delivery
    end

    # 10. Execute final validation through the real worker.
    #
    # Failure is expected, so do not use run_delayed_job!,
    # which requires a successful job execution.

    validation_job = accrual.delayed_jobs.first

    expect(validation_job)
      .not_to be_nil

    validation_job_id = validation_job.id

    expect(
      worker.run(validation_job)
    ).to eq(false)

    # 11. Verify the workflow remains available for review.
    expect(accrual.reload.state)
      .to eq('final_validation_failed')

    expect(
      Workflow::AccrualJob.exists?(accrual_id)
    ).to eq(true)

    # 12. Verify Delayed Job records the validation failure.
    failed_job = Delayed::Job.find(validation_job_id)

    expect(failed_job.last_error)
      .to be_present

    expect(failed_job.attempts)
      .to be > 0

    # 13. Successful completion must remain blocked.
    expect(
      Workflow::AccrualMailer
    ).not_to have_received(:done)

    verify_no_completed_archive!(accrual_id)

    # 14. Verify unaffected preservation content remains intact.
    verify_existing_content!

    new_files.except(missing_file_name).each do |name, content|
      expect(
        read_storage_file(
          main_root,
          "#{test_prefix}/#{name}"
        )
      ).to eq(content)
    end

    # 15. The missing object's CFS metadata must remain available
    # for investigation and subsequent recovery.
    expect(
      CfsFile.exists?(missing_file.id)
    ).to eq(true)
  end
end