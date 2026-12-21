# frozen_string_literal: true

class Assessor::Response < ApplicationRecord
  belongs_to :assessor_task_element,
             class_name: 'Assessor::TaskElement',
             foreign_key: 'assessor_task_element_id'

  validates_inclusion_of :subtask,
                         in: %w(checksum content_type fits error),
                         allow_blank: true

  validates_inclusion_of :status,
                         in: %w(fetched processing handled),
                         allow_blank: true

  QUEUE_URL = Settings.message_queues.assessor_to_medusa_url
  SQS = QueueManager.instance.sqs_client
  FITS_STOP_FILE = File.join(Rails.root, 'fits_stop.txt')

  # Persist assessment responses before removing their
  # corresponding messages from SQS.
  def self.fetch_message
    response = SQS.receive_message(
      queue_url: QUEUE_URL,
      max_number_of_messages: 1
    )

    sqs_message = response.data.messages.first

    return nil unless sqs_message

    message = JSON.parse(sqs_message.body)

    file_identifier = message["file_identifier"]

    # Preserve existing connectivity test message handling.
    if file_identifier == "test-id"
      SQS.delete_message(
        {
          queue_url: QUEUE_URL,
          receipt_handle: sqs_message.receipt_handle
        }
      )

      raise StandardError.new("test assessor message: #{message}")
    end

    subtask = case message["type"]
              when "FITS"
                "fits"
              when "CHECKSUM"
                "checksum"
              when "CONTENT_TYPE"
                "content_type"
              else
                "error"
              end

    passthrough = JSON.parse(message["passthrough"])

    element = Assessor::TaskElement.find_by(
      id: passthrough["medusa_assessor_task"]
    )

    unless element
      raise StandardError.new(
        "cannot find task for response: #{message}"
      )
    end

    # Save the response before acknowledging the SQS message.
    # Raise an exception if database persistence fails.
    assessor_response = Assessor::Response.create!(
      assessor_task_element_id: element.id,
      subtask: subtask,
      content: message.to_json,
      status: "fetched"
    )

    SQS.delete_message(
      {
        queue_url: QUEUE_URL,
        receipt_handle: sqs_message.receipt_handle
      }
    )

    assessor_response
  end

  def handle
    self.status = "processing"
    self.save!

    message = JSON.parse(self.content)

    cfs_file = CfsFile.find_by(
      id: message["file_identifier"]
    )

    unless cfs_file
      raise StandardError.new(
        "no CfsFile found for assessor message: #{self.content}"
      )
    end

    case self.subtask
    when "fits"
      if cfs_file.fits_result.new?
        # TODO: Alert and otherwise improve handling.
        Rails.logger.warn(
          "fits file not found after success assessor response"
        )

        cfs_file.update_attribute(:fits_serialized, false)
      else
        cfs_file.update_attribute(:fits_serialized, true)
        cfs_file.update_fields_from_fits
      end

    when "checksum"
      new_md5_sum = message["CHECKSUM"]

      cfs_file.set_fixity(new_md5_sum)
      cfs_file.save

    when "content_type"
      new_content_type_name = message["CONTENT_TYPE"]

      cfs_file.update_content_type_from_assessor(
        new_content_type_name
      )

      # Persist the detected content type before marking
      # the Assessor response as handled.
      cfs_file.save!

    else
      # TODO: Alert and otherwise improve handling.
      Rails.logger.warn(
        "Error response from Medusa Assessor Service: #{self.content}"
      )
    end

    Sunspot.commit

    self.status = "handled"
    self.save!
  end
end
