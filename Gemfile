# frozen_string_literal: true

source 'https://rubygems.org'

# Ruby 3.4 / Rails 8.1 upgrade
ruby '3.4.13'
gem 'rails', '~> 8.1.4', '>= 8.1.4.1'

# Asset pipeline
gem 'sprockets-rails'

# Core application dependencies
gem 'addressable'
gem 'alma_api', git: 'https://github.com/UIUCLibrary/alma-api-batch'
gem 'auto_html'
gem 'auto_strip_attributes'
gem 'config', '~> 5.6', '>= 5.6.1'
gem 'dalli'
gem 'haml'
gem 'haml-rails'
gem 'passenger'
gem 'pg'
gem 'postgresql_cursor'
gem 'responders'
gem 'rsync'
gem 'sass'
gem 'simple_form'
gem 'simple_memoize'
gem 'valid_email'
gem 'logger'

gem 'net-http-digest_auth',
    git: 'https://github.com/medusa-project/net-http-digest_auth.git'

gem 'ruby-filemagic'

# Frontend dependencies used by the application
gem 'jquery-datatables-rails'
gem 'jquery-rails'
gem 'jquery-ui-rails'
gem 'clipboard-rails'
gem 'chart-js-rails'
gem 'localtime-rails'
gem 'tinymce-rails'
gem 'underscore-rails'
gem 'underscore-string-rails'

# Messaging and AWS
gem 'amq-protocol'
gem 'amqp_helper', '~> 0.2.0',
    git: 'https://github.com/medusa-project/amqp_helper.git'

gem 'aws-sdk'
gem 'aws-sdk-sqs', '1.67.0'

# Application dependencies
gem 'bcrypt-ruby'
gem 'bootstrap-sass'
gem 'bootstrap-datepicker-rails'
gem 'bunny'
gem 'cancancan'
gem 'coffee-rails'
gem 'daemons'
gem 'daemons-rails'
gem 'httparty'
gem 'csv'
gem 'jbuilder'
gem 'marcel'
gem 'net-ldap'
# Compile from source for Rocky Linux 8 (GLIBC 2.28) compatibility.
gem 'nokogiri', '>= 1.10.4', force_ruby_platform: true
gem 'omniauth'
gem 'omniauth-shibboleth'
gem 'rails-jquery-autocomplete'
gem 'react-rails'
gem 'babel-transpiler'
gem 'sassc-rails'
gem 'uglifier'

# Background jobs
gem 'delayed_job_active_record'
gem 'rbtree', '~> 0.4.6'

# Additional application dependencies
gem 'draper'
gem 'oink'
gem 'will_paginate'
gem 'will_paginate-bootstrap'
gem 'uuid'
gem 'csv_builder'
gem 'font-awesome-rails'
gem 'multi_json'

# Maintained Paperclip fork for Rails 8 / Ruby 3.4 compatibility.
gem 'kt-paperclip', '8.0.1', require: 'paperclip'

gem 'yajl-ruby'

# Search and indexing
gem 'progress_bar'
gem 'abbrev'
gem 'sunspot_rails'

gem 'browser'
gem 'chartkick'
gem 'chronic'
gem 'hex_string'
gem 'lmdb'

# Medusa storage
gem 'medusa_storage',
    git: 'https://github.com/medusa-project/medusa_storage.git',
    branch: 'main'

gem 'io-like', '~> 0.3.1'

gem 'os'
gem 'pdfjs_viewer-rails'

gem 'send_file_with_range',
    git: 'https://github.com/tom-sherman/send_file_with_range.git',
    branch: 'master'

# RSpec and Factory Bot
group :development, :test do
  gem 'byebug'
  gem 'factory_bot_rails'
  gem 'puma'
  gem 'rspec-rails', '~> 8.1'
  gem 'shoulda-matchers'
  gem 'sunspot_solr'
  gem 'better_errors'
  gem 'binding_of_caller'
end

# Development tools
group :development do
  gem 'capistrano', '~> 3.17.1'
  gem 'capistrano-bundler'
  gem 'capistrano-passenger'
  gem 'capistrano-rails'
  gem 'capistrano-rbenv'
  gem 'routler'
  gem 'traceroute'
end

# RSpec backend testing and Cucumber frontend testing
group :test do
  # Database cleanup
  gem 'database_cleaner-active_record'

  # API, JSON, coverage, and Solr testing
  gem 'json_spec'
  gem 'simplecov', require: false
  gem 'sunspot_test'

  # Cucumber integration testing
  gem 'cucumber-rails', require: false
  gem 'capybara'
  gem 'capybara-email'

  # Browser automation for JavaScript scenarios
  gem 'selenium-webdriver'

  # Messaging mocks
  gem 'bunny-mock',
      git: 'https://github.com/hading/bunny-mock.git'
end
