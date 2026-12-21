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

  let(:file_group) { destination_root.file_group }

  let(:accrual_job) do
    create(
      :workflow_accrual_job,
      cfs_directory: destination_root,
      state: 'await_assessment',
      assessment_start_time: 1.hour.ago,
      assessment_attempt_count: 1
    )
  end

  let(:assessment_email) do
    double('Assessment completion email', deliver_now: true)
  end

  let!(:cfs_file) do
    create(
      :cfs_file,
      cfs_directory: destination_root,
      name: 'preservation_file.wav',
      md5_sum: 'a' * 32,
      fits_serialized: true
    )
  end

  before do
    raise 'Accrual specs must run in test' unless Rails.env.test?

    accrual_job

    allow(Workflow::AccrualMailer)
      .to receive(:assessment_done)
      .with(accrual_job)
      .and_return(assessment_email)

    allow(Sunspot).to receive(:commit)
  end

  describe '#perform_await_assessment' do
    context 'when all assessments are complete' do
      it 'advances to final validation and schedules the next job' do
        expect(accrual_job.has_pending_assessments?).to eq(false)

        expect {
          accrual_job.perform_await_assessment
        }.to change(Delayed::Job, :count).by(1)

        expect(accrual_job.reload.state).to eq('final_validation')

        expect(assessment_email)
          .to have_received(:deliver_now).once

        next_job = Delayed::Job.order(id: :desc).first

        expect(next_job.handler)
          .to include('Workflow::AccrualJob')
      end
    end

    context 'when assessment work is incomplete' do
      before do
        # Isolate the decision to retry from the retry implementation.
        # The actual pending assessment checks remain active.
        allow(accrual_job).to receive(:retry_stale_assessments)
      end

      def expect_assessment_to_remain_pending
        expect(accrual_job.has_pending_assessments?).to eq(true)

        accrual_job.perform_await_assessment

        expect(accrual_job.reload.state).to eq('await_assessment')

        expect(accrual_job)
          .to have_received(:retry_stale_assessments).once

        expect(assessment_email)
          .not_to have_received(:deliver_now)
      end

      it 'does not advance when a checksum is missing' do
        cfs_file.update!(md5_sum: nil)

        expect_assessment_to_remain_pending
      end

      it 'does not advance when FITS serialization is missing' do
        cfs_file.update!(fits_serialized: false)

        expect_assessment_to_remain_pending
      end

      it 'does not advance when an Assessor task is incomplete' do
        create(
          :assessor_task_element,
          cfs_file: cfs_file,
          checksum: true,
          content_type: false,
          fits: false,
          sent_at: nil
        )

        expect_assessment_to_remain_pending
      end

      it 'does not advance when a directory assessment is pending' do
        child_directory = create(
          :cfs_directory,
          :with_parent_directory,
          parent: destination_root,
          path: '606/2216/1209133',
          root_cfs_directory: destination_root
        )

        Job::CfsInitialDirectoryAssessment.create!(
          file_group: file_group,
          cfs_directory: child_directory,
          file_count: 1
        )

        expect(accrual_job.has_pending_assessment_jobs?).to eq(true)

        expect_assessment_to_remain_pending
      end
    end

    context 'when the assessment retry limit is exceeded' do
      it 'raises an error rather than completing the accrual' do
        cfs_file.update!(md5_sum: nil)

        maximum_attempts =
          Settings.classes.workflow.accrual_job.assessment_attempt_count_max

        accrual_job.update!(
          assessment_attempt_count: maximum_attempts + 1
        )

        allow(accrual_job).to receive(:retry_stale_assessments)

        expect {
          accrual_job.perform_await_assessment
        }.to raise_error(
          RuntimeError,
          /Assessments are still pending/
        )

        expect(accrual_job.reload.state).to eq('await_assessment')

        expect(accrual_job)
          .not_to have_received(:retry_stale_assessments)

        expect(assessment_email)
          .not_to have_received(:deliver_now)
      end
    end
  end

  describe '#retry_stale_assessments' do
    let(:current_tasks) do
      double('Current Assessor tasks', count: 0)
    end

    before do
      allow(Assessor::Response)
        .to receive(:fetch_message)
        .and_return(nil)

      allow(Assessor::Task)
        .to receive(:current_tasks)
        .and_return(current_tasks)

      allow(accrual_job)
        .to receive(:cfs_directory)
        .and_return(destination_root)

      # Isolate external assessment scheduling while allowing the
      # accrual workflow to persist its state and queue real jobs.
      allow(destination_root)
        .to receive(:retry_stale_assessments)
    end

    context 'when assessments remain incomplete' do
      before do
        cfs_file.update!(md5_sum: nil)
      end

      it 'increments the retry counter and schedules another attempt' do
        expect {
          accrual_job.retry_stale_assessments
        }.to change(Delayed::Job, :count).by(1)

        accrual_job.reload

        expect(accrual_job.state).to eq('await_assessment')
        expect(accrual_job.assessment_attempt_count).to eq(2)

        expect(accrual_job.assessment_start_time)
          .to be_within(5.seconds).of(Time.current)

        expect(destination_root)
          .to have_received(:retry_stale_assessments).once

        next_job = Delayed::Job.order(id: :desc).first

        expect(next_job.run_at)
          .to be_within(5.seconds).of(30.minutes.from_now)

        expect(assessment_email)
          .not_to have_received(:deliver_now)
      end

      it 'does not restart assessments while Assessor tasks are active' do
        allow(current_tasks).to receive(:count).and_return(1)

        expect {
          accrual_job.retry_stale_assessments
        }.to change(Delayed::Job, :count).by(1)

        expect(accrual_job.reload.state).to eq('await_assessment')
        expect(accrual_job.assessment_attempt_count).to eq(2)

        expect(destination_root)
          .not_to have_received(:retry_stale_assessments)

        expect(assessment_email)
          .not_to have_received(:deliver_now)
      end
    end

    context 'when assessments have finished' do
      it 'recovers the workflow and advances to final validation' do
        expect {
          accrual_job.retry_stale_assessments
        }.to change(Delayed::Job, :count).by(1)

        expect(accrual_job.reload.state).to eq('final_validation')

        expect(destination_root)
          .not_to have_received(:retry_stale_assessments)

        expect(assessment_email)
          .to have_received(:deliver_now).once
      end
    end

    context 'when fetching Assessor responses fails' do
      it 'preserves the workflow and schedules another retry' do
        cfs_file.update!(md5_sum: nil)

        allow(Assessor::Response)
          .to receive(:fetch_message)
          .and_raise(StandardError, 'Simulated SQS failure')

        expect {
          accrual_job.retry_stale_assessments
        }.to change(Delayed::Job, :count).by(1)

        expect(accrual_job.reload.state).to eq('await_assessment')
        expect(accrual_job.assessment_attempt_count).to eq(2)

        next_job = Delayed::Job.order(id: :desc).first

        expect(next_job.run_at)
          .to be_within(5.seconds).of(30.minutes.from_now)

        expect(assessment_email)
          .not_to have_received(:deliver_now)
      end
    end
  end
end
