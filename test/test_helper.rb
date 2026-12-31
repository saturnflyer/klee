# frozen_string_literal: true

require "simplecov"
SimpleCov.start

if ENV["CI"]
  require "simplecov"
  SimpleCov.start do
    skip "/test/"
    enable_coverage :branch
  end
end

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "klee"
require "debug"

require "minitest/autorun"
