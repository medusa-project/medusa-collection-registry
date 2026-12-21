#!/bin/bash
set -e

cd /app

# Initialize Rails test configuration.
if [ ! -f config/settings/test.local.yml ]; then
  echo "Creating test.local.yml from test-local-ci.yml..."
  cp config/settings/test-local-ci.yml config/settings/test.local.yml
fi

# Initialize Solr configuration.
if [ ! -f config/sunspot.yml ]; then
  echo "Creating sunspot.yml from sunspot.yml.template..."
  cp config/sunspot.yml.template config/sunspot.yml
fi

# Wait for dependent services.
wait-for-it postgres:5432 --strict -- echo "PostgreSQL is up"
wait-for-it memcached:11211 --strict -- echo "Memcached is up"
wait-for-it rabbitmq:5672 --strict -- echo "RabbitMQ is up"
wait-for-it sunspot:8983 --strict -- echo "Solr is up"
wait-for-it sqs-mock:9324 --strict -- echo "SQS Mock is up"
wait-for-it minio:9000 --strict -- echo "MinIO is up"

# Initialize S3-compatible test storage.
echo "Initializing S3 test storage..."

bundle exec ruby -r aws-sdk-s3 -e '
  s3 = Aws::S3::Client.new(
    endpoint: "http://minio:9000",
    region: "us-east-1",
    access_key_id: ENV.fetch("MINIO_ROOT_USER"),
    secret_access_key: ENV.fetch("MINIO_ROOT_PASSWORD"),
    force_path_style: true
  )

  bucket = "medusa-local-main"

  if s3.list_buckets.buckets.any? { |b| b.name == bucket }
    puts "Bucket #{bucket} already exists."
  else
    s3.create_bucket(bucket: bucket)
    puts "Created bucket #{bucket}."
  end
'

# Set the database environment to test.
echo "Setting database environment to test..."
RAILS_ENV=test bundle exec rails db:environment:set

# Prepare the test database.
echo "Preparing the test database..."
RAILS_ENV=test bundle exec rails db:drop db:create db:schema:load
RAILS_ENV=test bundle exec rails db:migrate

# Execute the requested test suite.
exec "$@"